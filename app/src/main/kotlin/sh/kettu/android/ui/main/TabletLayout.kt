package cn.sparkon.tutti.ui.main
import cn.sparkon.tutti.ui.common.consumeTopSafeInsets
import cn.sparkon.tutti.ui.common.topSafeInsetPadding

import androidx.compose.animation.AnimatedVisibility
import androidx.compose.animation.fadeIn
import androidx.compose.animation.fadeOut
import androidx.compose.animation.slideInHorizontally
import androidx.compose.animation.slideOutHorizontally
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.interaction.MutableInteractionSource
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.BoxWithConstraints
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxHeight
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.navigationBarsPadding
import androidx.compose.foundation.layout.offset
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.LazyRow
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.BasicTextField
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.Text
import androidx.compose.material3.VerticalDivider
import androidx.compose.material3.rememberModalBottomSheetState
import androidx.compose.runtime.Composable
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.SideEffect
import androidx.compose.runtime.Stable
import androidx.compose.runtime.compositionLocalOf
import androidx.compose.runtime.getValue
import androidx.compose.runtime.key
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.runtime.staticCompositionLocalOf
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.SolidColor
import androidx.compose.ui.input.key.Key
import androidx.compose.ui.input.key.KeyEvent
import androidx.compose.ui.input.key.KeyEventType
import androidx.compose.ui.input.key.isAltPressed
import androidx.compose.ui.input.key.isCtrlPressed
import androidx.compose.ui.input.key.isMetaPressed
import androidx.compose.ui.input.key.isShiftPressed
import androidx.compose.ui.input.key.key
import androidx.compose.ui.input.key.onPreviewKeyEvent
import androidx.compose.ui.input.key.type
import androidx.compose.ui.platform.LocalView
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.role
import androidx.compose.ui.semantics.selected
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import java.util.concurrent.atomic.AtomicBoolean
import cn.sparkon.tutti.app.AppRoute
import cn.sparkon.tutti.app.AppSection
import cn.sparkon.tutti.app.KettuStrings
import cn.sparkon.tutti.app.SessionPanelKind
import cn.sparkon.tutti.app.SessionRef
import cn.sparkon.tutti.theme.KettuBrandIcon
import cn.sparkon.tutti.theme.KettuColors
import cn.sparkon.tutti.theme.KettuIcon
import cn.sparkon.tutti.theme.KettuIconView
import cn.sparkon.tutti.theme.KettuType
import cn.sparkon.tutti.theme.Palette
import cn.sparkon.tutti.theme.tabular
import cn.sparkon.tutti.ui.bots.BotPanelSection
import cn.sparkon.tutti.ui.common.DotMatrix
import cn.sparkon.tutti.ui.common.KettuButton
import cn.sparkon.tutti.ui.common.KettuButtonStyle
import cn.sparkon.tutti.ui.common.ModalBottomSheet
import cn.sparkon.tutti.ui.common.PHONE_TOP_BAR_HEIGHT_DP
import cn.sparkon.tutti.ui.common.kettuShadow
import sh.kettu.kit.model.PluginPanelId

// ============================================================================
// Adaptive Tablet Width Thresholds & Layout Geometry
// ============================================================================

/** Minimum window width where Kettu switches from phone shell to tablet adaptive shell. */
val TABLET_MIN_WIDTH: Dp = 600.dp

/** Minimum window width where Column 1 sidebar or Column 3 workbench can dock alongside Column 2. */
val TABLET_DOCK_TWO_WIDTH: Dp = 820.dp

/** Minimum window width where Column 1 sidebar and Column 3 workbench dock simultaneously (3-column). */
val TABLET_WIDE_WIDTH: Dp = 1100.dp

/** Default Column 1 unified sidebar width on wide landscape tablets (>= 1060dp). */
val TABLET_SIDEBAR_WIDTH: Dp = 320.dp

/** Compact docked Column 1 sidebar width on mid-size tablets (820dp ..< 1060dp). */
val TABLET_COMPACT_SIDEBAR_WIDTH: Dp = 304.dp

/** Widened Column 1 width when presenting the You settings list so host rows stay single-line. */
val TABLET_YOU_SIDEBAR_WIDTH: Dp = 360.dp

/** Compact docked You sidebar width on mid-size tablets (820dp ..< 1060dp). */
val TABLET_COMPACT_YOU_SIDEBAR_WIDTH: Dp = 336.dp

/** Column 3 Workbench / Bot / Overview width on wide 3-column tablets (>= 1100dp). */
val TABLET_WORKBENCH_WIDTH: Dp = 402.dp

/** Column 3 Workbench / Bot / Overview width when docked in 2-column tablets (820dp ..< 1100dp). */
val TABLET_COMPACT_WORKBENCH_WIDTH: Dp = 360.dp

/** Maximum centered sheet width for New Session presented as a bottom sheet on tablet. */
val TABLET_NEW_SESSION_SHEET_MAX_WIDTH: Dp = 640.dp

/** Comfortable reading width cap for conversation content on wide tablets (matches desktop). */
val TABLET_CONVERSATION_MAX_WIDTH: Dp = 720.dp

/** Adaptive shell layout tiers aligned across iOS, HarmonyOS, and Android tablets/foldables. */
enum class TabletLayoutMode {
    /** Narrower than 600dp: phone layout (bottom dock + New session FAB + sheet Workbench). */
    Compact,
    /** 600dp ..< 820dp (unfolded foldable / narrow split): full-width root + slide-over sidebar drawer + floating Column 3. */
    Medium,
    /** 820dp ..< 1100dp (2-column split): docked sidebar OR docked Column 3 (2-column yield). */
    Docked,
    /** 1100dp and wider (landscape tablet): docked sidebar + detail + docked Column 3 simultaneously. */
    Wide,
}

/** Resolves the adaptive tablet layout tier for [widthDp]. */
fun resolveTabletLayoutMode(widthDp: Dp): TabletLayoutMode = when {
    widthDp < TABLET_MIN_WIDTH -> TabletLayoutMode.Compact
    widthDp < TABLET_DOCK_TWO_WIDTH -> TabletLayoutMode.Medium
    widthDp < TABLET_WIDE_WIDTH -> TabletLayoutMode.Docked
    else -> TabletLayoutMode.Wide
}

/** Whether [mode] supports docking two columns side-by-side (sidebar + detail, or detail + Column 3). */
fun canDockTwoColumns(mode: TabletLayoutMode): Boolean =
    mode == TabletLayoutMode.Docked || mode == TabletLayoutMode.Wide

/** Whether [mode] supports docking all three columns simultaneously (sidebar + detail + Column 3). */
fun canDockThreeColumns(mode: TabletLayoutMode): Boolean =
    mode == TabletLayoutMode.Wide

/** Resolves docked Column 1 sidebar width for Home vs. You settings mode at [availableWidth]. */
fun resolveTabletSidebarWidth(availableWidth: Dp, showingYou: Boolean): Dp {
    val compactDocked = availableWidth < 1060.dp
    return if (showingYou) {
        if (compactDocked) TABLET_COMPACT_YOU_SIDEBAR_WIDTH else TABLET_YOU_SIDEBAR_WIDTH
    } else {
        if (compactDocked) TABLET_COMPACT_SIDEBAR_WIDTH else TABLET_SIDEBAR_WIDTH
    }
}

/** Resolves docked Column 3 width for [TabletLayoutMode.Docked] vs. [TabletLayoutMode.Wide]. */
fun resolveDockedColumn3Width(mode: TabletLayoutMode): Dp =
    if (mode == TabletLayoutMode.Wide) TABLET_WORKBENCH_WIDTH else TABLET_COMPACT_WORKBENCH_WIDTH

/** Resolves the Medium-mode slide-over drawer width clamped safely within the available viewport. */
fun resolveMediumSidebarWidth(availableWidth: Dp, showingYou: Boolean): Dp {
    val preferred = if (showingYou) TABLET_COMPACT_YOU_SIDEBAR_WIDTH else TABLET_SIDEBAR_WIDTH
    val maxWidth = (availableWidth - 64.dp).coerceAtLeast(280.dp)
    return minOf(preferred, maxWidth)
}

/** Resolves the Medium-mode floating Column 3 width clamped safely within the detail pane. */
fun resolveFloatingColumn3Width(availableWidth: Dp): Dp {
    val maxWidth = (availableWidth - 28.dp).coerceAtLeast(280.dp)
    return minOf(TABLET_WORKBENCH_WIDTH, maxWidth)
}

/** Whether Column 3 should dock beside Column 2 rather than float over its trailing edge. */
fun shouldDockTabletColumn3(mode: TabletLayoutMode, isFullScreenArtifact: Boolean): Boolean =
    canDockTwoColumns(mode) && !isFullScreenArtifact

/**
 * Whether Column 1 unified sidebar should persistently dock beside Column 2.
 * Docks in [TabletLayoutMode.Docked] and [TabletLayoutMode.Wide] across all primary sections and You,
 * automatically yielding in [TabletLayoutMode.Docked] whenever Column 3 is docked open.
 */
fun shouldDockTabletSidebar(
    mode: TabletLayoutMode,
    sidebarOpenWide: Boolean,
    column3DockedOpen: Boolean = false,
    isFullScreenArtifact: Boolean = false,
): Boolean = !isFullScreenArtifact &&
    canDockTwoColumns(mode) &&
    sidebarOpenWide &&
    (canDockThreeColumns(mode) || !column3DockedOpen)

/**
 * Whether Column 2 renders the primary section screen directly when no detail route is open.
 * - `Sessions`: renders directly whenever Column 1 sidebar is not docked ([TabletLayoutMode.Medium]
 *   foldables/portrait tablets, or [TabletLayoutMode.Docked]/[TabletLayoutMode.Wide] when collapsed).
 * - `Artifacts` / `Routines` / `Usage`: always renders directly in Column 2 (beside the docked sidebar
 *   when `>= 820dp`, or full-width when collapsed / Medium).
 */
fun shouldShowPrimaryInDetail(
    hasDetailRoute: Boolean,
    showsDockedSidebar: Boolean,
    selectedSection: AppSection,
): Boolean = !hasDetailRoute && (selectedSection != AppSection.Sessions || !showsDockedSidebar)

/**
 * Whether the top-leading sidebar toggle control is available for the current tablet layout.
 * Always exposed on tablet/foldable shells unless a full-screen artifact hides navigation chrome.
 */
fun shouldShowTabletSidebarToggle(
    mode: TabletLayoutMode,
    isFullScreenArtifact: Boolean = false,
): Boolean = !isFullScreenArtifact && mode != TabletLayoutMode.Compact

/**
 * Computes the next detail back stack when an item is selected from the tablet Column 1 sidebar
 * (either the docked Wide sidebar or the Medium slide-over drawer):
 * - [AppRoute.NewSession] pushes on top so the centered modal sheet preserves the active detail route.
 * - [AppRoute.You] pushes on top when opened from the Sessions sidebar so leaving You returns to it.
 * - Selections made from the docked You settings sidebar keep [AppRoute.You] as the base and replace
 *   the trailing settings sub-page instead of accumulating unbounded history.
 * - Primary destinations from the Sessions sidebar replace the detail root cleanly.
 */
fun resolveTabletSidebarNavigationStack(
    currentStack: List<AppRoute>,
    route: AppRoute,
    sidebarShowsYou: Boolean,
): List<AppRoute> {
    if (route is AppRoute.NewSession) {
        return if (currentStack.lastOrNull() == route) currentStack else currentStack + route
    }
    if (sidebarShowsYou) {
        val youIndex = currentStack.indexOfLast { it is AppRoute.You }
        val base = if (youIndex >= 0) currentStack.take(youIndex + 1) else listOf(AppRoute.You)
        return if (route is AppRoute.You) base else base + route
    }
    if (route is AppRoute.You) {
        return if (currentStack.lastOrNull() == route) currentStack else currentStack + route
    }
    return listOf(route)
}

// ============================================================================
// Column 3 Context, Shared State & CompositionLocals
// ============================================================================

/** Selected Overview inbox item displayed side-by-side in tablet Column 3. */
data class TabletOverviewSelection(
    val hostId: String,
    val parentId: String,
)

/** What tablet Column 3 currently presents, derived from Column 2's active route. */
sealed interface TabletColumn3Context {
    data class Session(
        val ref: SessionRef,
        val title: String? = null,
        val waitingRequestCount: Int = 0,
    ) : TabletColumn3Context

    data class Bot(
        val hostId: String,
        val botId: String,
        val name: String? = null,
        val hostName: String? = null,
    ) : TabletColumn3Context

    data object Overview : TabletColumn3Context
    data object None : TabletColumn3Context
}

/**
 * Shared state for tablet Column 1 sidebar visibility, Column 3 Workbench / Bot / Overview pane,
 * and the hardware keyboard shortcuts sheet. Exposed via [LocalTabletWorkbenchState] so Session,
 * Overview, Bot, and Workbench screens plug straight into Column 3 without modifying the shell.
 */
@Stable
class TabletWorkbenchState {
    /** Whether Column 3 is open. */
    var isOpen: Boolean by mutableStateOf(false)

    /** Whether Column 3 is docked beside Column 2 ([TabletLayoutMode.Docked]/[TabletLayoutMode.Wide]) rather than floating. */
    var isDocked: Boolean by mutableStateOf(false)

    /** Whether Column 1 sidebar is shown in [TabletLayoutMode.Docked]/[TabletLayoutMode.Wide] mode (toggled by Ctrl+B or sidebar button). */
    var sidebarOpenWide: Boolean by mutableStateOf(true)

    /** Whether Column 1 slide-over drawer is open in [TabletLayoutMode.Medium] mode. */
    var sidebarOpenMedium: Boolean by mutableStateOf(false)

    /** Active built-in tool page open inside Column 3 (`null` renders the Workbench tile grid unless [selectedPluginPanel] is set). */
    var selectedPanel: SessionPanelKind? by mutableStateOf(null)

    /** Active declarative plugin panel open inside Column 3 (`null` unless a plugin tile is drilled in). */
    var selectedPluginPanel: PluginPanelId? by mutableStateOf(null)

    /** Whether any built-in or plugin tool panel is currently drilled in inside Column 3. */
    val hasSelectedPanel: Boolean
        get() = selectedPanel != null || selectedPluginPanel != null

    /** Whether the Swarm panel is expanded across Column 2+3 on tablets (`>= 700dp` wide mode). */
    var isSwarmMaximized: Boolean by mutableStateOf(false)

    /** Active Bot panel tab when Column 3 displays a Bot column. */
    var selectedBotTab: BotPanelSection by mutableStateOf(BotPanelSection.Tasks)

    /** Selected Overview item displayed side-by-side in Column 3 when Overview is active in Column 2. */
    var overviewDetail: TabletOverviewSelection? by mutableStateOf(null)

    /** Whether the in-app hardware keyboard shortcuts sheet (`Ctrl+/`) is visible. */
    var shortcutsSheetOpen: Boolean by mutableStateOf(false)

    /** Whether Column 1 sidebar is currently visible for [mode]. */
    fun isSidebarVisible(
        mode: TabletLayoutMode,
        hasColumn3Context: Boolean = false,
    ): Boolean = when (mode) {
        TabletLayoutMode.Wide -> sidebarOpenWide
        TabletLayoutMode.Docked -> sidebarOpenWide && !(isOpen && hasColumn3Context)
        TabletLayoutMode.Medium -> sidebarOpenMedium
        TabletLayoutMode.Compact -> false
    }

    /** Toggles Column 1 sidebar visibility for [mode], honoring 2-column yield in [TabletLayoutMode.Docked]. */
    fun toggleSidebar(
        mode: TabletLayoutMode,
        hasColumn3Context: Boolean = false,
    ) {
        when (mode) {
            TabletLayoutMode.Wide -> sidebarOpenWide = !sidebarOpenWide
            TabletLayoutMode.Docked -> {
                if (isOpen && hasColumn3Context) {
                    isOpen = false
                    sidebarOpenWide = true
                } else {
                    sidebarOpenWide = !sidebarOpenWide
                }
            }
            TabletLayoutMode.Medium -> {
                sidebarOpenMedium = !sidebarOpenMedium
                if (sidebarOpenMedium) {
                    isOpen = false
                }
            }
            TabletLayoutMode.Compact -> Unit
        }
    }

    /** Explicitly sets Column 1 sidebar visibility for [mode]. */
    fun setSidebarOpen(mode: TabletLayoutMode, open: Boolean) {
        when (mode) {
            TabletLayoutMode.Wide -> sidebarOpenWide = open
            TabletLayoutMode.Docked -> {
                sidebarOpenWide = open
                if (open) isOpen = false
            }
            TabletLayoutMode.Medium -> {
                sidebarOpenMedium = open
                if (open) isOpen = false
            }
            TabletLayoutMode.Compact -> Unit
        }
    }

    /** Closes the temporary slide-over drawer when selecting an item in [TabletLayoutMode.Medium] mode. */
    fun closeSidebarIfMedium(mode: TabletLayoutMode) {
        if (mode == TabletLayoutMode.Medium) {
            sidebarOpenMedium = false
        }
    }

    /** Toggles Column 3 open or closed. */
    fun toggle() {
        isOpen = !isOpen
    }

    /** Opens Column 3, optionally drilling directly into [panel]. */
    fun open(panel: SessionPanelKind? = null) {
        if (panel != null) {
            if (panel != SessionPanelKind.Swarm) isSwarmMaximized = false
            selectedPanel = panel
            selectedPluginPanel = null
        }
        isOpen = true
    }

    /** Opens Column 3 and drills directly into a plugin [panelId]. */
    fun openPluginPanel(panelId: PluginPanelId) {
        selectedPanel = null
        selectedPluginPanel = panelId
        isSwarmMaximized = false
        isOpen = true
    }

    /** Closes Column 3 without losing its docked preference. */
    fun close() {
        isOpen = false
        isSwarmMaximized = false
    }

    /** Navigates back from an open Workbench tool or plugin panel to the 3-column Workbench grid. */
    fun backToGrid() {
        selectedPanel = null
        selectedPluginPanel = null
        isSwarmMaximized = false
    }

    /** Toggles Swarm panel full-width expansion on tablets. */
    fun toggleSwarmMaximized() {
        if (selectedPanel == SessionPanelKind.Swarm) {
            isSwarmMaximized = !isSwarmMaximized
        }
    }

    /** Selects an Overview inbox item for side-by-side inspection in Column 3 and opens Column 3. */
    fun selectOverviewDetail(hostId: String, parentId: String) {
        overviewDetail = TabletOverviewSelection(hostId = hostId, parentId = parentId)
        isOpen = true
    }

    fun openShortcuts() {
        shortcutsSheetOpen = true
    }

    fun closeShortcuts() {
        shortcutsSheetOpen = false
    }

    fun toggleShortcuts() {
        shortcutsSheetOpen = !shortcutsSheetOpen
    }

    /**
     * Reconciles Column 3 selection when Column 2 navigates between different contexts.
     * - Switching to [TabletColumn3Context.None] closes Column 3 and clears stale panel/overview state.
     * - Switching between different sessions resets [selectedPanel] back to the Workbench grid.
     * - Switching between different bots resets [selectedBotTab] back to [BotPanelSection.Tasks].
     * - Leaving [TabletColumn3Context.Overview] clears [overviewDetail].
     */
    fun onContextChanged(previous: TabletColumn3Context, next: TabletColumn3Context) {
        if (contextIdentity(previous) == contextIdentity(next)) return
        if (next is TabletColumn3Context.None) {
            isOpen = false
            selectedPanel = null
            selectedPluginPanel = null
            isSwarmMaximized = false
            overviewDetail = null
            return
        }
        if (previous is TabletColumn3Context.Overview && next !is TabletColumn3Context.Overview) {
            overviewDetail = null
        }
        when (next) {
            is TabletColumn3Context.Session -> {
                selectedPanel = null
                selectedPluginPanel = null
                isSwarmMaximized = false
            }
            is TabletColumn3Context.Bot -> selectedBotTab = BotPanelSection.Tasks
            TabletColumn3Context.Overview -> Unit
            TabletColumn3Context.None -> Unit
        }
    }

    private fun contextIdentity(ctx: TabletColumn3Context): String = when (ctx) {
        is TabletColumn3Context.Session -> "session:${ctx.ref.hostId}/${ctx.ref.sessionId}"
        is TabletColumn3Context.Bot -> "bot:${ctx.hostId}/${ctx.botId}"
        TabletColumn3Context.Overview -> "overview"
        TabletColumn3Context.None -> "none"
    }
}

/** Remembers a [TabletWorkbenchState] scoped to the tablet root shell. */
@Composable
fun rememberTabletWorkbenchState(): TabletWorkbenchState = remember { TabletWorkbenchState() }

/** Live state for tablet Column 3 (`null` on compact phone layouts). */
val LocalTabletWorkbenchState = staticCompositionLocalOf<TabletWorkbenchState?> { null }

/**
 * Callback injected on wide tablets when Overview is open in Column 2 so tapping an inbox row
 * displays OverviewDetail side-by-side in Column 3 instead of pushing over the list.
 */
val LocalTabletOverviewSelect = staticCompositionLocalOf<((hostId: String, parentId: String) -> Unit)?> { null }

/** Callback injected on tablets so detail top bars can toggle Column 1 sidebar in place. */
val LocalTabletSidebarToggle = staticCompositionLocalOf<(() -> Unit)?> { null }

/** Whether the tablet sidebar (docked or slide-over drawer) is currently open. */
val LocalTabletSidebarOpen = staticCompositionLocalOf { false }

/** Whether the tablet sidebar is currently persistently docked beside Column 2. */
val LocalTabletSidebarDocked = staticCompositionLocalOf { false }

/** Whether the active Column 2 detail route has a previous route to return to on docked tablets. */
val LocalTabletDetailHasBack = staticCompositionLocalOf { false }

/**
 * Tracks whether a non-IME terminal viewport currently holds focus for hardware keyboard input,
 * so root tablet shortcuts (`1..9`, `Esc`) yield to the terminal even while the hidden soft-keyboard
 * field is unfocused.
 */
internal val LocalTerminalHardwareTypingState = staticCompositionLocalOf<AtomicBoolean?> { null }

/**
 * Maximum number of panel-contributed icon actions rendered in [TabletWorkbenchHeader]'s trailing
 * slot before the Column 3 close toggle, keeping the 360–402dp header uncrowded.
 */
internal const val TABLET_WORKBENCH_HEADER_MAX_ACTIONS = 2

/** Floating Column 3 card header height in dp (distinct from the docked top bar height). */
internal const val TABLET_WORKBENCH_FLOATING_HEADER_HEIGHT_DP = 52

/** Surface token role for [TabletWorkbenchHeader] and [TabletBotTabStrip]. */
internal enum class TabletWorkbenchHeaderSurfaceRole {
    /** Docked Column 3 header aligns with Column 1 and Column 2 top bars (`colors.app`). */
    App,
    /** Floating Column 3 card header retains elevated card chrome (`colors.card`). */
    Card,
}

/** Divider token role beneath [TabletWorkbenchHeader] and [TabletBotTabStrip]. */
internal enum class TabletWorkbenchHeaderDividerRole {
    /** Docked Column 3 divider aligns with Column 2 top bars (`colors.lineSubtle`). */
    LineSubtle,
    /** Floating Column 3 card divider matches the floating card outline (`colors.line`). */
    Line,
}

/** Pure height, surface, divider, and top safe-inset style resolved for Column 3 header chrome. */
internal data class TabletWorkbenchHeaderStyle(
    val heightDp: Int,
    val surfaceRole: TabletWorkbenchHeaderSurfaceRole,
    val dividerRole: TabletWorkbenchHeaderDividerRole,
    val applyTopSafeInset: Boolean,
)

/**
 * Resolves height, surface, divider, and top safe-inset tokens for Column 3 header chrome:
 * - Docked (`floating == false`): aligns strictly with Column 1 & 2 top bars
 *   ([PHONE_TOP_BAR_HEIGHT_DP], `colors.app`, `colors.lineSubtle`, owns top safe inset).
 * - Floating (`floating == true`): preserves floating card styling
 *   ([TABLET_WORKBENCH_FLOATING_HEADER_HEIGHT_DP], `colors.card`, `colors.line`, top safe inset
 *   owned by the outer floating card wrapper).
 */
internal fun resolveTabletWorkbenchHeaderStyle(floating: Boolean): TabletWorkbenchHeaderStyle =
    if (floating) {
        TabletWorkbenchHeaderStyle(
            heightDp = TABLET_WORKBENCH_FLOATING_HEADER_HEIGHT_DP,
            surfaceRole = TabletWorkbenchHeaderSurfaceRole.Card,
            dividerRole = TabletWorkbenchHeaderDividerRole.Line,
            applyTopSafeInset = false,
        )
    } else {
        TabletWorkbenchHeaderStyle(
            heightDp = PHONE_TOP_BAR_HEIGHT_DP,
            surfaceRole = TabletWorkbenchHeaderSurfaceRole.App,
            dividerRole = TabletWorkbenchHeaderDividerRole.LineSubtle,
            applyTopSafeInset = true,
        )
    }

internal fun TabletWorkbenchHeaderStyle.surfaceColor(colors: KettuColors): Color = when (surfaceRole) {
    TabletWorkbenchHeaderSurfaceRole.App -> colors.app
    TabletWorkbenchHeaderSurfaceRole.Card -> colors.card
}

internal fun TabletWorkbenchHeaderStyle.dividerColor(colors: KettuColors): Color = when (dividerRole) {
    TabletWorkbenchHeaderDividerRole.LineSubtle -> colors.lineSubtle
    TabletWorkbenchHeaderDividerRole.Line -> colors.line
}

/**
 * Declarative icon button contributed by an embedded Column 3 panel into [TabletWorkbenchHeader].
 *
 * When [menuContent] is provided, it is composed inside the same anchor [Box] as the icon button
 * so Material 3 `DropdownMenu` anchors directly beneath the button in the outer header.
 */
data class TabletWorkbenchHeaderAction(
    val id: String,
    val icon: KettuIcon,
    val contentDescription: String,
    val enabled: Boolean = true,
    val loading: Boolean = false,
    val onClick: () -> Unit,
    val menuContent: (@Composable () -> Unit)? = null,
)

/**
 * Declarative header metadata and trailing actions contributed by an active embedded Column 3
 * screen into [TabletWorkbenchHeader] via [LocalTabletWorkbenchHeaderSlot].
 */
data class TabletWorkbenchHeaderContribution(
    val ownerKey: Any,
    val title: String? = null,
    val subtitle: String? = null,
    val onBackOverride: (() -> Unit)? = null,
    val actions: List<TabletWorkbenchHeaderAction> = emptyList(),
)

/**
 * Single-owner state bridge between embedded Column 3 screens and the outer
 * [TabletWorkbenchHeader]. Clears are owner-key guarded so an outgoing panel's `onDispose`
 * never clobbers an incoming panel's contribution during same-frame switches.
 */
@Stable
class TabletWorkbenchHeaderSlot {
    var contribution: TabletWorkbenchHeaderContribution? by mutableStateOf(null)
        private set

    fun publish(value: TabletWorkbenchHeaderContribution) {
        if (contribution != value) {
            contribution = value
        }
    }

    fun clear(ownerKey: Any) {
        if (contribution?.ownerKey == ownerKey) {
            contribution = null
        }
    }
}

/**
 * Provided by [TabletWorkbenchColumn] so embedded screens register their title/subtitle/actions
 * into the single outer [TabletWorkbenchHeader] instead of rendering a duplicate inner top bar.
 */
val LocalTabletWorkbenchHeaderSlot = compositionLocalOf<TabletWorkbenchHeaderSlot?> { null }

/**
 * Declaratively publishes header metadata and trailing icon actions (capped at
 * [TABLET_WORKBENCH_HEADER_MAX_ACTIONS]) for an embedded Column 3 screen.
 * Safe no-op when [enabled] is `false` or when rendered standalone outside [TabletWorkbenchColumn].
 */
@Composable
fun RegisterTabletWorkbenchHeader(
    enabled: Boolean,
    title: String? = null,
    subtitle: String? = null,
    onBackOverride: (() -> Unit)? = null,
    actions: List<TabletWorkbenchHeaderAction> = emptyList(),
) {
    val slot = LocalTabletWorkbenchHeaderSlot.current ?: return
    val ownerKey = remember { Any() }

    if (enabled) {
        val contribution = TabletWorkbenchHeaderContribution(
            ownerKey = ownerKey,
            title = title,
            subtitle = subtitle,
            onBackOverride = onBackOverride,
            actions = actions.take(TABLET_WORKBENCH_HEADER_MAX_ACTIONS),
        )
        SideEffect {
            slot.publish(contribution)
        }
    } else {
        SideEffect {
            slot.clear(ownerKey)
        }
    }

    DisposableEffect(slot, ownerKey) {
        onDispose {
            slot.clear(ownerKey)
        }
    }
}

/** Pure presentation model resolved for [TabletWorkbenchHeader] (unit-tested on JVM). */
internal data class TabletWorkbenchHeaderModel(
    val title: String,
    val subtitle: String?,
    val showBackButton: Boolean,
    val acceptsContribution: Boolean,
    val showSwarmExpand: Boolean,
    val visibleActions: List<TabletWorkbenchHeaderAction>,
)

/**
 * Resolves the single-layer [TabletWorkbenchHeader] presentation model from Column 3 context,
 * panel drill-in state, and any active embedded panel [contribution], capping panel actions at
 * [maxActions] and ignoring stale contributions on non-contributing states (such as the grid).
 */
internal fun resolveTabletWorkbenchHeaderModel(
    context: TabletColumn3Context,
    selectedPanel: SessionPanelKind?,
    selectedPluginPanel: PluginPanelId?,
    hasOverviewDetail: Boolean,
    floating: Boolean,
    contribution: TabletWorkbenchHeaderContribution?,
    workbenchLabel: String = KettuStrings.t("Workbench"),
    botFallbackLabel: String = KettuStrings.t("Bot"),
    detailsLabel: String = KettuStrings.t("Details"),
    panelTitleResolver: (SessionPanelKind) -> String = { it.workbenchTitle() },
    maxActions: Int = TABLET_WORKBENCH_HEADER_MAX_ACTIONS,
): TabletWorkbenchHeaderModel {
    val actionLimit = maxActions.coerceAtLeast(0)
    return when (context) {
        is TabletColumn3Context.Session -> when {
            selectedPanel != null -> TabletWorkbenchHeaderModel(
                title = contribution?.title?.takeIf { it.isNotBlank() } ?: panelTitleResolver(selectedPanel),
                subtitle = contribution?.subtitle?.takeIf { it.isNotBlank() },
                showBackButton = true,
                acceptsContribution = true,
                showSwarmExpand = !floating && selectedPanel == SessionPanelKind.Swarm,
                visibleActions = contribution?.actions.orEmpty().take(actionLimit),
            )
            selectedPluginPanel != null -> TabletWorkbenchHeaderModel(
                title = contribution?.title?.takeIf { it.isNotBlank() } ?: selectedPluginPanel.viewId,
                subtitle = contribution?.subtitle?.takeIf { it.isNotBlank() },
                showBackButton = true,
                acceptsContribution = true,
                showSwarmExpand = false,
                visibleActions = contribution?.actions.orEmpty().take(actionLimit),
            )
            else -> TabletWorkbenchHeaderModel(
                title = workbenchLabel,
                subtitle = context.title?.takeIf { it.isNotBlank() },
                showBackButton = false,
                acceptsContribution = false,
                showSwarmExpand = false,
                visibleActions = emptyList(),
            )
        }
        is TabletColumn3Context.Bot -> TabletWorkbenchHeaderModel(
            title = context.name?.takeIf { it.isNotBlank() } ?: botFallbackLabel,
            subtitle = contribution?.subtitle?.takeIf { it.isNotBlank() }
                ?: context.hostName?.takeIf { it.isNotBlank() },
            showBackButton = false,
            acceptsContribution = true,
            showSwarmExpand = false,
            visibleActions = contribution?.actions.orEmpty().take(actionLimit),
        )
        TabletColumn3Context.Overview -> if (hasOverviewDetail) {
            TabletWorkbenchHeaderModel(
                title = contribution?.title?.takeIf { it.isNotBlank() } ?: detailsLabel,
                subtitle = contribution?.subtitle?.takeIf { it.isNotBlank() },
                showBackButton = false,
                acceptsContribution = true,
                showSwarmExpand = false,
                visibleActions = contribution?.actions.orEmpty().take(actionLimit),
            )
        } else {
            TabletWorkbenchHeaderModel(
                title = detailsLabel,
                subtitle = null,
                showBackButton = false,
                acceptsContribution = false,
                showSwarmExpand = false,
                visibleActions = emptyList(),
            )
        }
        TabletColumn3Context.None -> TabletWorkbenchHeaderModel(
            title = workbenchLabel,
            subtitle = null,
            showBackButton = false,
            acceptsContribution = false,
            showSwarmExpand = false,
            visibleActions = emptyList(),
        )
    }
}

// ============================================================================
// Adaptive Single-Sidebar Tablet Shell (2-Col / 3-Col / Slide-Over Drawer)
// ============================================================================

/**
 * Unified single-sidebar adaptive tablet shell matching iOS `SplitMain` + `TabletSidebar`:
 * - [TabletLayoutMode.Wide] (`>= 1100dp`): 320dp/360dp unified Sidebar | Detail Column (or
 *   [TabletEmptyDetailState]) | 402dp docked Column 3 (Workbench / Bot / Overview).
 * - [TabletLayoutMode.Docked] (`820..<1100dp`): 304dp/336dp docked Sidebar | Detail Column;
 *   opening docked 360dp Column 3 automatically yields the sidebar and vice versa.
 * - [TabletLayoutMode.Medium] (`600..<820dp`, unfolded foldables & narrow splits): full-width
 *   root/detail with a top-left Sidebar toggle sliding over the unified drawer and floating Column 3.
 * - Full-screen Artifact viewer (`isFullScreenArtifact == true`): hides sidebar and Column 3 so the
 *   artifact spans full tablet width, restoring all columns upon exit.
 * - RequestBar is mounted at most once at any moment to keep `barHeightDp` strictly single-owner.
 */
@Composable
fun TabletAdaptiveShell(
    availableWidth: Dp,
    selectedSection: AppSection,
    hasDetailRoute: Boolean,
    onSelectSection: (AppSection) -> Unit,
    onNewSession: () -> Unit,
    sidebarContent: @Composable () -> Unit,
    detailContent: @Composable () -> Unit,
    modifier: Modifier = Modifier,
    detailHasBack: Boolean = false,
    isFullScreenArtifact: Boolean = false,
    showingYouSidebar: Boolean = false,
    column3Context: TabletColumn3Context = TabletColumn3Context.None,
    workbenchState: TabletWorkbenchState = rememberTabletWorkbenchState(),
    workbenchAttention: Boolean = false,
    shortcutHandlers: TabletKeyboardShortcutHandlers? = null,
    onOpenWorkbenchPanel: ((SessionPanelKind) -> Unit)? = null,
    onSideChat: (() -> Unit)? = null,
    onOutline: (() -> Unit)? = null,
    onFindInSession: (() -> Unit)? = null,
    onSessionInfo: (() -> Unit)? = null,
    sidebarRequestBar: (@Composable () -> Unit)? = null,
    primaryDetailContent: (@Composable () -> Unit)? = null,
    emptyDetailContent: (@Composable () -> Unit)? = null,
    workbenchGridContent: (@Composable (SessionRef, (SessionPanelKind) -> Unit) -> Unit)? = null,
    workbenchPanelContent: (@Composable (SessionRef, SessionPanelKind) -> Unit)? = null,
    workbenchPluginPanelContent: (@Composable (SessionRef, PluginPanelId) -> Unit)? = null,
    botColumnContent: (@Composable (hostId: String, botId: String, tab: BotPanelSection) -> Unit)? = null,
    overviewDetailContent: (@Composable (TabletOverviewSelection) -> Unit)? = null,
) {
    @Suppress("UNUSED_VARIABLE")
    val unusedSelectSection = onSelectSection
    @Suppress("UNUSED_VARIABLE")
    val unusedWorkbenchAttention = workbenchAttention
    val colors = Palette.colors
    val mode = resolveTabletLayoutMode(availableWidth)
    val dockedColumn3 = shouldDockTabletColumn3(mode, isFullScreenArtifact)
    val hasColumn3Context = column3Context !is TabletColumn3Context.None
    val showDockedColumn3 = dockedColumn3 && workbenchState.isOpen && hasColumn3Context
    val showsDockedSidebar = shouldDockTabletSidebar(
        mode = mode,
        sidebarOpenWide = workbenchState.sidebarOpenWide,
        column3DockedOpen = showDockedColumn3,
        isFullScreenArtifact = isFullScreenArtifact,
    )
    val showsPrimaryInDetail = shouldShowPrimaryInDetail(
        hasDetailRoute = hasDetailRoute,
        showsDockedSidebar = showsDockedSidebar,
        selectedSection = selectedSection,
    )
    val showSidebarToggle = shouldShowTabletSidebarToggle(
        mode = mode,
        isFullScreenArtifact = isFullScreenArtifact,
    )
    val isSidebarOpen = when (mode) {
        TabletLayoutMode.Wide,
        TabletLayoutMode.Docked -> showsDockedSidebar
        TabletLayoutMode.Medium -> workbenchState.sidebarOpenMedium
        TabletLayoutMode.Compact -> false
    }
    val sidebarWidth = resolveTabletSidebarWidth(
        availableWidth = availableWidth,
        showingYou = showingYouSidebar && showsDockedSidebar,
    )
    val swarmInColumn3 = workbenchState.isOpen &&
        hasColumn3Context &&
        column3Context is TabletColumn3Context.Session &&
        workbenchState.selectedPanel == SessionPanelKind.Swarm
    val swarmMaximized = swarmInColumn3 && workbenchState.isSwarmMaximized
    val dockedColumn3Width = if (swarmInColumn3 && mode == TabletLayoutMode.Wide) {
        minOf(560.dp, availableWidth * 0.48f).coerceAtLeast(resolveDockedColumn3Width(mode))
    } else {
        resolveDockedColumn3Width(mode)
    }
    val mediumDrawerWidth = resolveMediumSidebarWidth(
        availableWidth = availableWidth,
        showingYou = false,
    )
    val floatingColumn3Width = if (swarmInColumn3) {
        minOf(560.dp, (availableWidth - 28.dp).coerceAtLeast(280.dp))
    } else {
        resolveFloatingColumn3Width(availableWidth)
    }

    SideEffect {
        workbenchState.isDocked = dockedColumn3
    }

    LaunchedEffect(mode) {
        if (mode != TabletLayoutMode.Medium) {
            workbenchState.sidebarOpenMedium = false
        }
    }

    var lastContext by remember { mutableStateOf(column3Context) }
    LaunchedEffect(column3Context) {
        workbenchState.onContextChanged(lastContext, column3Context)
        lastContext = column3Context
    }

    val sidebarToggleCallback: () -> Unit = remember(workbenchState, mode, showSidebarToggle, hasColumn3Context) {
        {
            if (showSidebarToggle) {
                workbenchState.toggleSidebar(mode, hasColumn3Context = hasColumn3Context)
            }
        }
    }

    val effectiveShortcutHandlers = remember(shortcutHandlers, workbenchState, sidebarToggleCallback) {
        shortcutHandlers?.copy(
            toggleSidebar = {
                sidebarToggleCallback()
                shortcutHandlers.toggleSidebar()
            },
            toggleHelp = {
                workbenchState.toggleShortcuts()
                shortcutHandlers.toggleHelp()
            },
        )
    }

    val overviewSelectCallback: ((String, String) -> Unit)? =
        if (canDockTwoColumns(mode) && column3Context is TabletColumn3Context.Overview) {
            { hostId, parentId -> workbenchState.selectOverviewDetail(hostId, parentId) }
        } else {
            null
        }

    val terminalHardwareTyping = remember { AtomicBoolean(false) }
    val rootView = LocalView.current
    val keyModifier = if (effectiveShortcutHandlers != null) {
        Modifier.kettuTabletKeyboardShortcuts(
            handlers = effectiveShortcutHandlers,
            // Asked at each key, as the fields come and go below: the view with the focus knows
            // whether it takes text, for a Compose field, the terminal and a web page alike.
            isTyping = {
                rootView.rootView.findFocus()?.onCheckIsTextEditor() == true ||
                    terminalHardwareTyping.get()
            },
        )
    } else {
        Modifier
    }

    CompositionLocalProvider(
        LocalTabletWorkbenchState provides workbenchState,
        LocalTabletOverviewSelect provides overviewSelectCallback,
        LocalTabletSidebarToggle provides if (showSidebarToggle) sidebarToggleCallback else null,
        LocalTabletSidebarOpen provides isSidebarOpen,
        LocalTabletSidebarDocked provides showsDockedSidebar,
        LocalTabletDetailHasBack provides detailHasBack,
        LocalTerminalHardwareTypingState provides terminalHardwareTyping,
    ) {
        Box(
            modifier = modifier
                .fillMaxSize()
                .background(colors.app)
                .then(keyModifier),
        ) {
            if (isFullScreenArtifact) {
                Box(modifier = Modifier.fillMaxSize()) {
                    detailContent()
                }
            } else if (canDockTwoColumns(mode)) {
                Row(modifier = Modifier.fillMaxSize()) {
                    AnimatedVisibility(
                        visible = showsDockedSidebar,
                        enter = slideInHorizontally(initialOffsetX = { -it }) + fadeIn(),
                        exit = slideOutHorizontally(targetOffsetX = { -it }) + fadeOut(),
                    ) {
                        Row(modifier = Modifier.fillMaxHeight()) {
                            TabletSidebarColumn(
                                width = sidebarWidth,
                                sidebarContent = sidebarContent,
                                sidebarRequestBar = if (showingYouSidebar) null else sidebarRequestBar,
                            )
                            VerticalDivider(thickness = 0.5.dp, color = colors.line)
                        }
                    }

                    if (!swarmMaximized) {
                        Box(
                            modifier = Modifier
                                .weight(1f)
                                .fillMaxHeight()
                                .background(colors.app),
                        ) {
                            TabletDetailHost(
                                hasDetailRoute = hasDetailRoute,
                                showsPrimaryInDetail = showsPrimaryInDetail,
                                detailContent = detailContent,
                                primaryDetailContent = primaryDetailContent,
                                emptyDetailContent = emptyDetailContent,
                                onNewSession = onNewSession,
                                onOpenShortcuts = { workbenchState.openShortcuts() },
                            )
                        }
                    }

                    AnimatedVisibility(
                        visible = showDockedColumn3,
                        enter = slideInHorizontally(initialOffsetX = { it }) + fadeIn(),
                        exit = slideOutHorizontally(targetOffsetX = { it }) + fadeOut(),
                        modifier = if (swarmMaximized) Modifier.weight(1f) else Modifier,
                    ) {
                        Row(modifier = Modifier.fillMaxHeight()) {
                            if (!swarmMaximized) {
                                VerticalDivider(thickness = 0.5.dp, color = colors.line)
                            }
                            TabletWorkbenchColumn(
                                context = column3Context,
                                state = workbenchState,
                                floating = false,
                                onOpenPanel = { panel ->
                                    workbenchState.open(panel)
                                    onOpenWorkbenchPanel?.invoke(panel)
                                },
                                onSideChat = onSideChat,
                                onOutline = onOutline,
                                onFindInSession = onFindInSession,
                                onSessionInfo = onSessionInfo,
                                workbenchGridContent = workbenchGridContent,
                                workbenchPanelContent = workbenchPanelContent,
                                workbenchPluginPanelContent = workbenchPluginPanelContent,
                                botColumnContent = botColumnContent,
                                overviewDetailContent = overviewDetailContent,
                                modifier = if (swarmMaximized) {
                                    Modifier.fillMaxSize()
                                } else {
                                    Modifier
                                        .width(dockedColumn3Width)
                                        .fillMaxHeight()
                                },
                            )
                        }
                    }
                }
            } else {
                // Medium mode (600..<820dp, unfolded foldables & narrow splits): full-width primary/detail
                // pane at root with a slide-over unified sidebar drawer and floating Column 3 card.
                Box(
                    modifier = Modifier
                        .fillMaxSize()
                        .background(colors.app),
                ) {
                    TabletDetailHost(
                        hasDetailRoute = hasDetailRoute,
                        showsPrimaryInDetail = showsPrimaryInDetail,
                        detailContent = detailContent,
                        primaryDetailContent = primaryDetailContent,
                        emptyDetailContent = emptyDetailContent,
                        onNewSession = onNewSession,
                        onOpenShortcuts = { workbenchState.openShortcuts() },
                    )

                    val showFloatingColumn3 = workbenchState.isOpen && hasColumn3Context
                    androidx.compose.animation.AnimatedVisibility(
                        visible = showFloatingColumn3,
                        enter = slideInHorizontally(initialOffsetX = { it / 2 }) + fadeIn(),
                        exit = slideOutHorizontally(targetOffsetX = { it / 2 }) + fadeOut(),
                        modifier = Modifier
                            .align(Alignment.TopEnd)
                            .topSafeInsetPadding()
                            .padding(top = 56.dp, bottom = 108.dp, end = 10.dp),
                    ) {
                        TabletWorkbenchColumn(
                            context = column3Context,
                            state = workbenchState,
                            floating = true,
                            onOpenPanel = { panel ->
                                workbenchState.open(panel)
                                onOpenWorkbenchPanel?.invoke(panel)
                            },
                            onSideChat = onSideChat,
                            onOutline = onOutline,
                            onFindInSession = onFindInSession,
                            onSessionInfo = onSessionInfo,
                            workbenchGridContent = workbenchGridContent,
                            workbenchPanelContent = workbenchPanelContent,
                            workbenchPluginPanelContent = workbenchPluginPanelContent,
                            botColumnContent = botColumnContent,
                            overviewDetailContent = overviewDetailContent,
                            modifier = Modifier
                                .widthIn(max = floatingColumn3Width)
                                .width(floatingColumn3Width)
                                .fillMaxHeight(),
                        )
                    }

                    val showMediumDrawer = workbenchState.sidebarOpenMedium
                    androidx.compose.animation.AnimatedVisibility(
                        visible = showMediumDrawer,
                        enter = fadeIn(),
                        exit = fadeOut(),
                        modifier = Modifier.fillMaxSize(),
                    ) {
                        Box(
                            modifier = Modifier
                                .fillMaxSize()
                                .background(colors.scrim)
                                .clickable(
                                    interactionSource = remember { MutableInteractionSource() },
                                    indication = null,
                                    onClick = { workbenchState.sidebarOpenMedium = false },
                                ),
                        )
                    }

                    val drawerShape = RoundedCornerShape(topEnd = 20.dp, bottomEnd = 20.dp)
                    androidx.compose.animation.AnimatedVisibility(
                        visible = showMediumDrawer,
                        enter = slideInHorizontally(initialOffsetX = { -it }),
                        exit = slideOutHorizontally(targetOffsetX = { -it }),
                        modifier = Modifier
                            .align(Alignment.CenterStart)
                            .fillMaxHeight(),
                    ) {
                        TabletSidebarColumn(
                            width = mediumDrawerWidth,
                            sidebarContent = sidebarContent,
                            sidebarRequestBar = if (hasDetailRoute && !showingYouSidebar) sidebarRequestBar else null,
                            modifier = Modifier
                                .kettuShadow(
                                    elevation = 16.dp,
                                    shape = drawerShape,
                                )
                                .clip(drawerShape)
                                .border(0.5.dp, colors.line, drawerShape),
                        )
                    }
                }
            }

            if (workbenchState.shortcutsSheetOpen) {
                KeyboardShortcutsSheet(
                    onDismiss = { workbenchState.closeShortcuts() },
                )
            }
        }
    }
}

@Composable
private fun TabletDetailHost(
    hasDetailRoute: Boolean,
    showsPrimaryInDetail: Boolean,
    detailContent: @Composable () -> Unit,
    primaryDetailContent: (@Composable () -> Unit)?,
    emptyDetailContent: (@Composable () -> Unit)?,
    onNewSession: () -> Unit,
    onOpenShortcuts: () -> Unit,
) {
    if (hasDetailRoute) {
        detailContent()
    } else if (showsPrimaryInDetail && primaryDetailContent != null) {
        primaryDetailContent()
    } else if (emptyDetailContent != null) {
        emptyDetailContent()
    } else {
        TabletEmptyDetailState(
            onNewSession = onNewSession,
            onOpenShortcuts = onOpenShortcuts,
        )
    }
}

@Composable
private fun TabletSidebarColumn(
    width: Dp,
    sidebarContent: @Composable () -> Unit,
    sidebarRequestBar: (@Composable () -> Unit)?,
    modifier: Modifier = Modifier,
) {
    val colors = Palette.colors
    // Content hosted inside Column 1 (such as YouScreen) should never show a Column 2 sidebar toggle.
    CompositionLocalProvider(
        LocalTabletSidebarToggle provides null,
        LocalTabletSidebarOpen provides false,
        LocalTabletSidebarDocked provides false,
        LocalTabletDetailHasBack provides false,
    ) {
        Column(
            modifier = modifier
                .width(width)
                .fillMaxHeight()
                .background(colors.app),
        ) {
            Box(
                modifier = Modifier
                    .weight(1f)
                    .fillMaxWidth(),
            ) {
                sidebarContent()
            }
            if (sidebarRequestBar != null) {
                Box(
                    modifier = Modifier
                        .fillMaxWidth()
                        .navigationBarsPadding()
                        .padding(start = 12.dp, end = 12.dp, top = 6.dp, bottom = 14.dp),
                ) {
                    sidebarRequestBar()
                }
            }
        }
    }
}

// ============================================================================
// Unified Sidebar Primary Section Rows (Sessions / Artifacts / Routines / Usage)
// ============================================================================

/**
 * Horizontal navigation rows pinned at the top of the unified tablet sidebar (matching iOS `TabletSidebar`),
 * replacing the separate Material 3 Navigation Rail.
 */
@Composable
fun TabletSidebarSectionRows(
    selectedSection: AppSection,
    onSelectSection: (AppSection) -> Unit,
    modifier: Modifier = Modifier,
) {
    val colors = Palette.colors
    val items = listOf(
        Triple(AppSection.Sessions, KettuIcon.Sessions, KettuStrings.t("Sessions")),
        Triple(AppSection.Artifacts, KettuIcon.Artifacts, KettuStrings.t("Artifacts")),
        Triple(AppSection.Routines, KettuIcon.Routines, KettuStrings.t("Routines")),
        Triple(AppSection.Usage, KettuIcon.Usage, KettuStrings.t("Usage")),
    )
    Column(
        modifier = modifier
            .fillMaxWidth()
            .padding(start = 10.dp, end = 10.dp, top = 4.dp, bottom = 6.dp),
        verticalArrangement = Arrangement.spacedBy(2.dp),
    ) {
        items.forEach { (section, icon, label) ->
            val active = selectedSection == section
            Row(
                modifier = Modifier
                    .fillMaxWidth()
                    .height(38.dp)
                    .clip(RoundedCornerShape(10.dp))
                    .background(if (active) colors.selected else Color.Transparent)
                    .semantics {
                        role = Role.Tab
                        selected = active
                        contentDescription = label
                    }
                    .clickable { onSelectSection(section) }
                    .padding(horizontal = 10.dp),
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.spacedBy(10.dp),
            ) {
                KettuIconView(
                    icon = icon,
                    size = 18.dp,
                    tint = if (active) colors.ink else colors.iconInk,
                )
                Text(
                    text = label,
                    style = KettuType.rowTitle.copy(
                        fontSize = 14.5.sp,
                        fontWeight = if (active) FontWeight.SemiBold else FontWeight.Normal,
                    ),
                    color = if (active) colors.ink else colors.ink2,
                    maxLines = 1,
                    overflow = TextOverflow.Ellipsis,
                    modifier = Modifier.weight(1f),
                )
            }
        }
        Spacer(Modifier.height(6.dp))
        HorizontalDivider(
            thickness = 0.5.dp,
            color = colors.lineSubtle,
            modifier = Modifier.padding(horizontal = 2.dp),
        )
    }
}

// ============================================================================
// Shell Header Buttons & Clean Empty Detail State
// ============================================================================

/** Top-left sidebar visibility toggle button for the tablet navigation rail and detail headers. */
@Composable
fun TabletSidebarToggleButton(
    isOpen: Boolean,
    onClick: () -> Unit,
    modifier: Modifier = Modifier,
) {
    val colors = Palette.colors
    val label = KettuStrings.t("Toggle sidebar")
    Box(
        modifier = modifier
            .size(40.dp)
            .clip(CircleShape)
            .background(if (isOpen) colors.selected else Color.Transparent)
            .semantics {
                role = Role.Button
                contentDescription = label
            }
            .clickable(onClick = onClick),
        contentAlignment = Alignment.Center,
    ) {
        KettuIconView(
            icon = KettuIcon.Sidebar,
            size = 20.dp,
            tint = if (isOpen) colors.ink else colors.ink2,
        )
    }
}

/**
 * Top-right Workbench panel toggle button anchored in the exact same trailing corner whether
 * Column 3 is open or closed, with an orange attention dot when requests wait while closed.
 */
@Composable
fun TabletWorkbenchToggleButton(
    isOpen: Boolean,
    hasAttention: Boolean,
    onClick: () -> Unit,
    modifier: Modifier = Modifier,
) {
    val colors = Palette.colors
    val label = if (isOpen) KettuStrings.t("Close Workbench") else KettuStrings.t("Open Workbench")
    Box(
        modifier = modifier
            .size(36.dp)
            .clip(CircleShape)
            .background(if (isOpen) colors.controlTint else Color.Transparent)
            .semantics {
                role = Role.Button
                contentDescription = label
            }
            .clickable(onClick = onClick),
        contentAlignment = Alignment.Center,
    ) {
        KettuIconView(
            icon = KettuIcon.Panel,
            size = 18.dp,
            tint = if (isOpen) colors.control else colors.ink,
        )
        if (hasAttention && !isOpen) {
            Box(
                modifier = Modifier
                    .align(Alignment.TopEnd)
                    .offset(x = (-3).dp, y = 3.dp)
                    .size(7.dp)
                    .clip(CircleShape)
                    .background(colors.attDot),
            )
        }
    }
}

/** Compact icon button opening the in-app hardware keyboard shortcuts reference sheet (`Ctrl+/`). */
@Composable
fun KeyboardShortcutsButton(
    onClick: () -> Unit,
    modifier: Modifier = Modifier,
) {
    val colors = Palette.colors
    val label = KettuStrings.t("Keyboard shortcuts")
    Box(
        modifier = modifier
            .size(40.dp)
            .clip(CircleShape)
            .semantics {
                role = Role.Button
                contentDescription = label
            }
            .clickable(onClick = onClick),
        contentAlignment = Alignment.Center,
    ) {
        KettuIconView(
            icon = KettuIcon.Keyboard,
            size = 20.dp,
            tint = colors.ink3,
        )
    }
}

/**
 * Clean empty detail placeholder shown in Column 2 when no session or page is open on tablet.
 * Includes a top-leading sidebar toggle, real Kettu fox mark, soft-blue primary action, and Ctrl+/ hint.
 */
@Composable
fun TabletEmptyDetailState(
    onNewSession: () -> Unit,
    onOpenShortcuts: () -> Unit,
    modifier: Modifier = Modifier,
) {
    val colors = Palette.colors
    val sidebarToggle = LocalTabletSidebarToggle.current
    val sidebarOpen = LocalTabletSidebarOpen.current
    Box(
        modifier = modifier
            .fillMaxSize()
            .background(colors.app),
    ) {
        if (sidebarToggle != null) {
            Box(
                modifier = Modifier
                    .align(Alignment.TopStart)
                    .topSafeInsetPadding()
                    .padding(horizontal = 12.dp, vertical = 8.dp),
            ) {
                TabletSidebarToggleButton(
                    isOpen = sidebarOpen,
                    onClick = sidebarToggle,
                )
            }
        }
        Column(
            modifier = Modifier
                .align(Alignment.Center)
                .padding(32.dp)
                .widthIn(max = 360.dp),
            horizontalAlignment = Alignment.CenterHorizontally,
            verticalArrangement = Arrangement.spacedBy(12.dp),
        ) {
            KettuBrandIcon(size = 52.dp, elevated = true)
            Spacer(Modifier.height(2.dp))
            Text(
                text = KettuStrings.t("Select a session"),
                style = KettuType.navTitle.copy(fontSize = 20.sp, fontWeight = FontWeight.SemiBold),
                color = colors.ink,
                textAlign = TextAlign.Center,
            )
            Text(
                text = KettuStrings.t("Pick a conversation from the sidebar, or start a new one."),
                style = KettuType.body,
                color = colors.ink3,
                textAlign = TextAlign.Center,
            )
            Spacer(Modifier.height(4.dp))
            KettuButton(
                text = KettuStrings.t("New session"),
                icon = KettuIcon.Plus,
                style = KettuButtonStyle.Primary,
                onClick = onNewSession,
            )
            Row(
                modifier = Modifier
                    .clip(RoundedCornerShape(10.dp))
                    .clickable(onClick = onOpenShortcuts)
                    .padding(horizontal = 10.dp, vertical = 6.dp),
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.spacedBy(6.dp),
            ) {
                KettuIconView(icon = KettuIcon.Keyboard, size = 15.dp, tint = colors.ink3)
                Text(
                    text = KettuStrings.t("Keyboard shortcuts"),
                    style = KettuType.facts,
                    color = colors.ink3,
                )
                TabletKeyCap(label = "Ctrl")
                Text(text = "+", style = KettuType.tag, color = colors.faint)
                TabletKeyCap(label = "/")
            }
        }
    }
}

// ============================================================================
// Column 3: Workbench / Bot / Overview Pane
// ============================================================================

/**
 * Tablet Column 3 (412dp wide when docked in landscape, floating card in portrait / half split):
 * - Session: Workbench 3-column tile grid + quick actions (or custom W3 grid hook), drilling into
 *   any [SessionPanelKind] with a `< Workbench` back bar.
 * - Bot: Tasks / Memory / Space segmented switcher + [botColumnContent].
 * - Overview: side-by-side detail inspection via [overviewDetailContent].
 */
@Composable
fun TabletWorkbenchColumn(
    context: TabletColumn3Context,
    state: TabletWorkbenchState,
    floating: Boolean,
    onOpenPanel: (SessionPanelKind) -> Unit,
    modifier: Modifier = Modifier,
    onSideChat: (() -> Unit)? = null,
    onOutline: (() -> Unit)? = null,
    onFindInSession: (() -> Unit)? = null,
    onSessionInfo: (() -> Unit)? = null,
    workbenchGridContent: (@Composable (SessionRef, (SessionPanelKind) -> Unit) -> Unit)? = null,
    workbenchPanelContent: (@Composable (SessionRef, SessionPanelKind) -> Unit)? = null,
    workbenchPluginPanelContent: (@Composable (SessionRef, PluginPanelId) -> Unit)? = null,
    botColumnContent: (@Composable (hostId: String, botId: String, tab: BotPanelSection) -> Unit)? = null,
    overviewDetailContent: (@Composable (TabletOverviewSelection) -> Unit)? = null,
) {
    val colors = Palette.colors
    val headerSlot = remember { TabletWorkbenchHeaderSlot() }
    val headerStyle = resolveTabletWorkbenchHeaderStyle(floating = floating)
    val headerSurfaceColor = headerStyle.surfaceColor(colors)
    val headerDividerColor = headerStyle.dividerColor(colors)
    val cardShape = RoundedCornerShape(if (floating) 24.dp else 0.dp)
    val containerMod = modifier
        .then(if (floating) Modifier.kettuShadow(elevation = 18.dp, shape = cardShape) else Modifier)
        .clip(cardShape)
        .background(colors.desk)
        .then(if (floating) Modifier.border(0.5.dp, colors.line, cardShape) else Modifier)

    // Shield Column 3 from Column 1/Column 2 sidebar chrome locals (matching TabletSidebarColumn),
    // and expose the declarative header slot so embedded panels never render a second top bar.
    CompositionLocalProvider(
        LocalTabletSidebarToggle provides null,
        LocalTabletSidebarOpen provides false,
        LocalTabletSidebarDocked provides false,
        LocalTabletDetailHasBack provides false,
        LocalTabletWorkbenchHeaderSlot provides headerSlot,
    ) {
        Column(modifier = containerMod) {
            TabletWorkbenchHeader(
                context = context,
                state = state,
                floating = floating,
                headerSlot = headerSlot,
                headerStyle = headerStyle,
            )
            HorizontalDivider(thickness = 0.5.dp, color = headerDividerColor)
            // TabletWorkbenchHeader (or the floating card wrapper) solely owns the top safe inset;
            // mark top statusBars + displayCutout consumed so nested screens never stack a second gap.
            Box(
                modifier = Modifier
                    .weight(1f)
                    .fillMaxWidth()
                    .consumeTopSafeInsets(),
            ) {
                when (context) {
                    is TabletColumn3Context.Session -> {
                        val panel = state.selectedPanel
                        val pluginPanel = state.selectedPluginPanel
                        if (panel != null) {
                            key(context.ref, panel) {
                                if (workbenchPanelContent != null) {
                                    workbenchPanelContent(context.ref, panel)
                                } else {
                                    TabletColumnPlaceholder(
                                        icon = panel.workbenchIcon(),
                                        text = panel.workbenchTitle(),
                                    )
                                }
                            }
                        } else if (pluginPanel != null) {
                            key(context.ref, pluginPanel) {
                                if (workbenchPluginPanelContent != null) {
                                    workbenchPluginPanelContent(context.ref, pluginPanel)
                                } else {
                                    TabletColumnPlaceholder(
                                        icon = KettuIcon.Apps,
                                        text = pluginPanel.viewId,
                                    )
                                }
                            }
                        } else if (workbenchGridContent != null) {
                            workbenchGridContent(context.ref, onOpenPanel)
                        } else {
                            DefaultTabletWorkbenchGrid(
                                waitingRequestCount = context.waitingRequestCount,
                                onOpenPanel = onOpenPanel,
                                onSideChat = onSideChat,
                                onOutline = onOutline,
                                onFindInSession = onFindInSession,
                                onSessionInfo = onSessionInfo,
                            )
                        }
                    }
                    is TabletColumn3Context.Bot -> {
                        Column(modifier = Modifier.fillMaxSize()) {
                            TabletBotTabStrip(
                                selected = state.selectedBotTab,
                                surfaceColor = headerSurfaceColor,
                                onSelect = { state.selectedBotTab = it },
                            )
                            HorizontalDivider(thickness = 0.5.dp, color = headerDividerColor)
                            Box(
                                modifier = Modifier
                                    .weight(1f)
                                    .fillMaxWidth(),
                            ) {
                                if (botColumnContent != null) {
                                    key(context.hostId, context.botId) {
                                        botColumnContent(context.hostId, context.botId, state.selectedBotTab)
                                    }
                                } else {
                                    TabletColumnPlaceholder(
                                        icon = KettuIcon.Bot,
                                        text = KettuStrings.t("Bot unavailable"),
                                    )
                                }
                            }
                        }
                    }
                    TabletColumn3Context.Overview -> {
                        val detail = state.overviewDetail
                        if (detail != null && overviewDetailContent != null) {
                            key(detail) {
                                overviewDetailContent(detail)
                            }
                        } else {
                            TabletColumnPlaceholder(
                                icon = KettuIcon.Overview,
                                text = KettuStrings.t("Select an item to inspect"),
                            )
                        }
                    }
                    TabletColumn3Context.None -> {
                        TabletColumnPlaceholder(
                            icon = KettuIcon.Panel,
                            text = KettuStrings.t("Open a session to use Workbench"),
                        )
                    }
                }
            }
        }
    }
}

@Composable
private fun TabletWorkbenchHeader(
    context: TabletColumn3Context,
    state: TabletWorkbenchState,
    floating: Boolean,
    headerSlot: TabletWorkbenchHeaderSlot,
    headerStyle: TabletWorkbenchHeaderStyle,
) {
    val colors = Palette.colors
    val contribution = headerSlot.contribution
    val headerModel = resolveTabletWorkbenchHeaderModel(
        context = context,
        selectedPanel = state.selectedPanel,
        selectedPluginPanel = state.selectedPluginPanel,
        hasOverviewDetail = state.overviewDetail != null,
        floating = floating,
        contribution = contribution,
    )
    val activeContribution = if (headerModel.acceptsContribution) contribution else null

    Row(
        modifier = Modifier
            .fillMaxWidth()
            .background(headerStyle.surfaceColor(colors))
            .then(if (headerStyle.applyTopSafeInset) Modifier.topSafeInsetPadding() else Modifier)
            .height(headerStyle.heightDp.dp)
            .padding(
                start = if (headerModel.showBackButton) 8.dp else 14.dp,
                end = 10.dp,
            ),
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(6.dp),
    ) {
        if (headerModel.showBackButton) {
            Box(
                modifier = Modifier
                    .size(34.dp)
                    .clip(CircleShape)
                    .semantics {
                        role = Role.Button
                        contentDescription = KettuStrings.t("Back")
                    }
                    .clickable {
                        val backOverride = activeContribution?.onBackOverride
                        if (backOverride != null) {
                            backOverride()
                        } else {
                            state.backToGrid()
                        }
                    },
                contentAlignment = Alignment.Center,
            ) {
                KettuIconView(
                    icon = KettuIcon.Back,
                    size = 18.dp,
                    tint = colors.ink,
                )
            }
        }

        Column(
            modifier = Modifier.weight(1f),
            verticalArrangement = Arrangement.spacedBy(1.dp),
        ) {
            Text(
                text = headerModel.title,
                style = KettuType.rowTitle.copy(fontSize = 15.sp, fontWeight = FontWeight.SemiBold),
                color = colors.ink,
                maxLines = 1,
                overflow = TextOverflow.Ellipsis,
            )
            if (!headerModel.subtitle.isNullOrBlank()) {
                Text(
                    text = headerModel.subtitle,
                    style = KettuType.facts.copy(fontSize = 12.sp),
                    color = colors.ink3,
                    maxLines = 1,
                    overflow = TextOverflow.Ellipsis,
                )
            }
        }

        headerModel.visibleActions.forEach { action ->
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

        if (headerModel.showSwarmExpand) {
            val expandLabel = if (state.isSwarmMaximized) KettuStrings.t("Collapse") else KettuStrings.t("Expand")
            Box(
                modifier = Modifier
                    .size(32.dp)
                    .clip(RoundedCornerShape(8.dp))
                    .background(if (state.isSwarmMaximized) colors.selected else Color.Transparent)
                    .semantics {
                        role = Role.Button
                        contentDescription = expandLabel
                    }
                    .clickable { state.toggleSwarmMaximized() },
                contentAlignment = Alignment.Center,
            ) {
                KettuIconView(
                    icon = KettuIcon.Expand,
                    size = 16.dp,
                    tint = if (state.isSwarmMaximized) colors.control else colors.ink2,
                )
            }
        }

        TabletWorkbenchToggleButton(
            isOpen = true,
            hasAttention = false,
            onClick = { state.close() },
        )
    }
}

@Composable
private fun TabletBotTabStrip(
    selected: BotPanelSection,
    surfaceColor: Color,
    onSelect: (BotPanelSection) -> Unit,
) {
    val colors = Palette.colors
    Row(
        modifier = Modifier
            .fillMaxWidth()
            .background(surfaceColor)
            .padding(horizontal = 14.dp, vertical = 8.dp)
            .clip(RoundedCornerShape(10.dp))
            .background(colors.subtle)
            .padding(3.dp),
        horizontalArrangement = Arrangement.spacedBy(2.dp),
    ) {
        BotPanelSection.entries.forEach { tab ->
            val active = tab == selected
            Box(
                modifier = Modifier
                    .weight(1f)
                    .height(30.dp)
                    .clip(RoundedCornerShape(8.dp))
                    .background(if (active) colors.card else Color.Transparent)
                    .clickable { onSelect(tab) },
                contentAlignment = Alignment.Center,
            ) {
                Text(
                    text = tab.localizedTitle(),
                    style = KettuType.pill.copy(
                        fontWeight = if (active) FontWeight.SemiBold else FontWeight.Medium,
                    ),
                    color = if (active) colors.ink else colors.ink3,
                    maxLines = 1,
                )
            }
        }
    }
}

@Composable
private fun TabletColumnPlaceholder(
    icon: KettuIcon,
    text: String,
) {
    val colors = Palette.colors
    Box(
        modifier = Modifier
            .fillMaxSize()
            .padding(32.dp),
        contentAlignment = Alignment.Center,
    ) {
        Column(
            horizontalAlignment = Alignment.CenterHorizontally,
            verticalArrangement = Arrangement.spacedBy(12.dp),
        ) {
            Box(
                modifier = Modifier
                    .size(48.dp)
                    .clip(RoundedCornerShape(14.dp))
                    .background(colors.subtle),
                contentAlignment = Alignment.Center,
            ) {
                KettuIconView(icon = icon, size = 22.dp, tint = colors.ink3)
            }
            Text(
                text = text,
                style = KettuType.body.copy(fontSize = 14.5.sp),
                color = colors.ink3,
                textAlign = TextAlign.Center,
            )
        }
    }
}

private data class WorkbenchTileSpec(
    val id: String,
    val title: String,
    val icon: KettuIcon,
    val panel: SessionPanelKind,
    val badge: String? = null,
    val attention: Boolean = false,
)

/**
 * Default 3-column Workbench grid + session quick actions matching `g14-tablet/_p-wb.html`.
 * Automatically superseded if Integration / W3 provides `workbenchGridContent`.
 */
@Composable
fun DefaultTabletWorkbenchGrid(
    waitingRequestCount: Int,
    onOpenPanel: (SessionPanelKind) -> Unit,
    modifier: Modifier = Modifier,
    onSideChat: (() -> Unit)? = null,
    onOutline: (() -> Unit)? = null,
    onFindInSession: (() -> Unit)? = null,
    onSessionInfo: (() -> Unit)? = null,
) {
    val colors = Palette.colors
    val tiles = listOf(
        WorkbenchTileSpec("files", KettuStrings.t("Files"), KettuIcon.Folder, SessionPanelKind.Files),
        WorkbenchTileSpec("changes", KettuStrings.t("Changes"), KettuIcon.GitCompare, SessionPanelKind.Changes),
        WorkbenchTileSpec("terminal", KettuStrings.t("Terminal"), KettuIcon.Terminal, SessionPanelKind.Terminal),
        WorkbenchTileSpec("browser", KettuStrings.t("Browser"), KettuIcon.Browser, SessionPanelKind.Browser),
        WorkbenchTileSpec("devices", KettuStrings.t("Devices"), KettuIcon.Devices, SessionPanelKind.Devices),
        WorkbenchTileSpec("computer", KettuStrings.t("Computer"), KettuIcon.Laptop, SessionPanelKind.Computer),
        WorkbenchTileSpec("board", KettuStrings.t("Board"), KettuIcon.Board, SessionPanelKind.Board),
        WorkbenchTileSpec("subsessions", KettuStrings.t("Sub-sessions"), KettuIcon.Subsession, SessionPanelKind.SubSessions),
        WorkbenchTileSpec(
            id = "requests",
            title = KettuStrings.t("Requests"),
            icon = KettuIcon.Inbox,
            panel = SessionPanelKind.Requests,
            badge = if (waitingRequestCount > 0) waitingRequestCount.toString() else null,
            attention = waitingRequestCount > 0,
        ),
        WorkbenchTileSpec("artifacts", KettuStrings.t("Artifacts"), KettuIcon.Artifacts, SessionPanelKind.Artifacts),
    )

    Column(
        modifier = modifier
            .fillMaxSize()
            .verticalScroll(rememberScrollState())
            .padding(16.dp),
        verticalArrangement = Arrangement.spacedBy(16.dp),
    ) {
        Column(verticalArrangement = Arrangement.spacedBy(10.dp)) {
            tiles.chunked(3).forEach { rowTiles ->
                Row(
                    modifier = Modifier.fillMaxWidth(),
                    horizontalArrangement = Arrangement.spacedBy(10.dp),
                ) {
                    rowTiles.forEach { tile ->
                        WorkbenchTileCard(
                            tile = tile,
                            onClick = { onOpenPanel(tile.panel) },
                            modifier = Modifier.weight(1f),
                        )
                    }
                    repeat(3 - rowTiles.size) {
                        Spacer(Modifier.weight(1f))
                    }
                }
            }
        }

        val actionShape = RoundedCornerShape(15.dp)
        Column(
            modifier = Modifier
                .fillMaxWidth()
                .clip(actionShape)
                .background(colors.card)
                .border(0.5.dp, colors.line, actionShape),
        ) {
            WorkbenchActionRow(
                icon = KettuIcon.SideChat,
                title = KettuStrings.t("Side chat"),
                shortcut = "Ctrl+J",
                enabled = onSideChat != null,
                onClick = { onSideChat?.invoke() },
            )
            HorizontalDivider(thickness = 0.5.dp, color = colors.line, modifier = Modifier.padding(start = 46.dp))
            WorkbenchActionRow(
                icon = KettuIcon.Outline,
                title = KettuStrings.t("Outline"),
                shortcut = null,
                enabled = onOutline != null,
                onClick = { onOutline?.invoke() },
            )
            HorizontalDivider(thickness = 0.5.dp, color = colors.line, modifier = Modifier.padding(start = 46.dp))
            WorkbenchActionRow(
                icon = KettuIcon.Search,
                title = KettuStrings.t("Find in session"),
                shortcut = "Ctrl+F",
                enabled = onFindInSession != null,
                onClick = { onFindInSession?.invoke() },
            )
            HorizontalDivider(thickness = 0.5.dp, color = colors.line, modifier = Modifier.padding(start = 46.dp))
            WorkbenchActionRow(
                icon = KettuIcon.Info,
                title = KettuStrings.t("Session info"),
                shortcut = null,
                enabled = onSessionInfo != null,
                onClick = { onSessionInfo?.invoke() },
            )
        }
    }
}

@Composable
private fun WorkbenchTileCard(
    tile: WorkbenchTileSpec,
    onClick: () -> Unit,
    modifier: Modifier = Modifier,
) {
    val colors = Palette.colors
    val shape = RoundedCornerShape(16.dp)
    Column(
        modifier = modifier
            .clip(shape)
            .background(colors.card)
            .border(
                width = if (tile.attention) 1.dp else 0.5.dp,
                color = if (tile.attention) colors.attRing else colors.line,
                shape = shape,
            )
            .clickable(onClick = onClick)
            .padding(horizontal = 8.dp, vertical = 14.dp),
        horizontalAlignment = Alignment.CenterHorizontally,
        verticalArrangement = Arrangement.spacedBy(8.dp),
    ) {
        Box(modifier = Modifier.size(34.dp), contentAlignment = Alignment.Center) {
            KettuIconView(
                icon = tile.icon,
                size = 21.dp,
                tint = if (tile.attention) colors.att else colors.ink,
            )
            if (tile.badge != null) {
                Box(
                    modifier = Modifier
                        .align(Alignment.TopEnd)
                        .offset(x = 6.dp, y = (-4).dp)
                        .heightIn(min = 16.dp)
                        .widthIn(min = 16.dp)
                        .clip(CircleShape)
                        .background(colors.attDot)
                        .padding(horizontal = 4.dp),
                    contentAlignment = Alignment.Center,
                ) {
                    Text(
                        text = tile.badge,
                        style = KettuType.tag.tabular.copy(fontSize = 10.sp, fontWeight = FontWeight.Bold),
                        color = Color.White,
                    )
                }
            }
        }
        Text(
            text = tile.title,
            style = KettuType.pill.copy(fontSize = 12.5.sp),
            color = colors.ink,
            maxLines = 1,
            overflow = TextOverflow.Ellipsis,
        )
    }
}

@Composable
private fun WorkbenchActionRow(
    icon: KettuIcon,
    title: String,
    shortcut: String?,
    enabled: Boolean,
    onClick: () -> Unit,
) {
    val colors = Palette.colors
    Row(
        modifier = Modifier
            .fillMaxWidth()
            .heightIn(min = 46.dp)
            .clickable(enabled = enabled, onClick = onClick)
            .padding(horizontal = 14.dp),
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(11.dp),
    ) {
        KettuIconView(
            icon = icon,
            size = 17.dp,
            tint = if (enabled) colors.iconInk else colors.disabled,
        )
        Text(
            text = title,
            style = KettuType.body.copy(fontSize = 15.sp),
            color = if (enabled) colors.ink else colors.disabled,
            maxLines = 1,
            overflow = TextOverflow.Ellipsis,
            modifier = Modifier.weight(1f),
        )
        if (shortcut != null) {
            Text(
                text = shortcut,
                style = KettuType.code.copy(fontSize = 12.sp),
                color = colors.faint,
            )
        }
        KettuIconView(icon = KettuIcon.ChevronRight, size = 14.dp, tint = colors.faint)
    }
}

private fun SessionPanelKind.workbenchTitle(): String = when (this) {
    SessionPanelKind.Files -> KettuStrings.t("Files")
    SessionPanelKind.Changes -> KettuStrings.t("Changes")
    SessionPanelKind.Terminal -> KettuStrings.t("Terminal")
    SessionPanelKind.Browser -> KettuStrings.t("Browser")
    SessionPanelKind.Devices -> KettuStrings.t("Devices")
    SessionPanelKind.Computer -> KettuStrings.t("Computer")
    SessionPanelKind.Board -> KettuStrings.t("Board")
    SessionPanelKind.SubSessions -> KettuStrings.t("Sub-sessions")
    SessionPanelKind.Requests -> KettuStrings.t("Requests")
    SessionPanelKind.Artifacts -> KettuStrings.t("Artifacts")
    SessionPanelKind.Swarm -> KettuStrings.t("Swarm")
}

private fun SessionPanelKind.workbenchIcon(): KettuIcon = when (this) {
    SessionPanelKind.Files -> KettuIcon.Folder
    SessionPanelKind.Changes -> KettuIcon.GitCompare
    SessionPanelKind.Terminal -> KettuIcon.Terminal
    SessionPanelKind.Browser -> KettuIcon.Browser
    SessionPanelKind.Devices -> KettuIcon.Devices
    SessionPanelKind.Computer -> KettuIcon.Laptop
    SessionPanelKind.Board -> KettuIcon.Board
    SessionPanelKind.SubSessions -> KettuIcon.Subsession
    SessionPanelKind.Requests -> KettuIcon.Inbox
    SessionPanelKind.Artifacts -> KettuIcon.Artifacts
    SessionPanelKind.Swarm -> KettuIcon.Share
}

// ============================================================================
// Hardware Keyboard Shortcuts Engine & Reference Sheet (g14-tablet/keys.html)
// ============================================================================

/** Shell-level callbacks invoked by Android tablet hardware keyboard shortcuts. */
data class TabletKeyboardShortcutHandlers(
    val newSession: () -> Unit = {},
    val search: () -> Unit = {},
    val openYou: () -> Unit = {},
    val toggleSidebar: () -> Unit = {},
    val goBack: () -> Unit = {},
    val toggleHelp: () -> Unit = {},
    val closeOrLeave: () -> Unit = {},
    val previousSession: () -> Unit = {},
    val nextSession: () -> Unit = {},
    /** Picks this option of the request on screen; false when there is none, so the key goes on. */
    val answerRequest: (Int) -> Boolean = { false },
    val stopActiveSession: () -> Unit = {},
    val findInSession: () -> Unit = {},
    val jumpToMessage: () -> Unit = {},
    val focusComposer: () -> Unit = {},
    val toggleSideChat: () -> Unit = {},
    val addFiles: () -> Unit = {},
    val openAttachMenu: () -> Unit = {},
    val toggleTerminal: () -> Unit = {},
    val newTerminal: () -> Unit = {},
)

/** Logical shortcut actions resolved from hardware keystrokes on Android tablets. */
sealed interface TabletShortcutAction {
    data object NewSession : TabletShortcutAction
    data object Search : TabletShortcutAction
    data object OpenYou : TabletShortcutAction
    data object ToggleSidebar : TabletShortcutAction
    data object GoBack : TabletShortcutAction
    data object ToggleHelp : TabletShortcutAction
    data object CloseOrLeave : TabletShortcutAction
    data object PreviousSession : TabletShortcutAction
    data object NextSession : TabletShortcutAction
    data class AnswerRequest(val number: Int) : TabletShortcutAction
    data object StopActiveSession : TabletShortcutAction
    data object FindInSession : TabletShortcutAction
    data object JumpToMessage : TabletShortcutAction
    data object FocusComposer : TabletShortcutAction
    data object ToggleSideChat : TabletShortcutAction
    data object AddFiles : TabletShortcutAction
    data object OpenAttachMenu : TabletShortcutAction
    data object ToggleTerminal : TabletShortcutAction
    data object NewTerminal : TabletShortcutAction
}

/**
 * Pure keystroke resolver mapping Android hardware keyboard chords (Ctrl / Shift / Alt, plus Meta
 * alias for external Mac keyboards) onto [TabletShortcutAction].
 * The keys without a modifier, `1..9` and Escape, belong to the text field while [textInputActive].
 */
fun matchTabletKeyStroke(
    key: Key,
    isCtrl: Boolean,
    isShift: Boolean,
    isAlt: Boolean,
    isMeta: Boolean = false,
    textInputActive: Boolean = false,
): TabletShortcutAction? {
    val primary = isCtrl || isMeta
    if (key == Key.Escape && !primary && !isShift && !isAlt && !textInputActive) {
        return TabletShortcutAction.StopActiveSession
    }
    if (isAlt && !primary && !isShift && key == Key.DirectionLeft) {
        return TabletShortcutAction.GoBack
    }
    if (!primary && !isShift && !isAlt && !textInputActive) {
        val digit = when (key) {
            Key.One -> 1
            Key.Two -> 2
            Key.Three -> 3
            Key.Four -> 4
            Key.Five -> 5
            Key.Six -> 6
            Key.Seven -> 7
            Key.Eight -> 8
            Key.Nine -> 9
            else -> null
        }
        if (digit != null) return TabletShortcutAction.AnswerRequest(digit)
    }
    if (!primary || isAlt) return null

    if (isShift) {
        return when (key) {
            Key.LeftBracket -> TabletShortcutAction.PreviousSession
            Key.RightBracket -> TabletShortcutAction.NextSession
            Key.J -> TabletShortcutAction.JumpToMessage
            Key.A -> TabletShortcutAction.OpenAttachMenu
            Key.Grave -> TabletShortcutAction.NewTerminal
            else -> null
        }
    }

    return when (key) {
        Key.N -> TabletShortcutAction.NewSession
        Key.K -> TabletShortcutAction.Search
        Key.Comma -> TabletShortcutAction.OpenYou
        Key.B -> TabletShortcutAction.ToggleSidebar
        Key.LeftBracket -> TabletShortcutAction.GoBack
        Key.Slash -> TabletShortcutAction.ToggleHelp
        Key.W -> TabletShortcutAction.CloseOrLeave
        Key.F -> TabletShortcutAction.FindInSession
        Key.L -> TabletShortcutAction.FocusComposer
        Key.J -> TabletShortcutAction.ToggleSideChat
        Key.U -> TabletShortcutAction.AddFiles
        Key.Grave -> TabletShortcutAction.ToggleTerminal
        else -> null
    }
}

/** Dispatches a resolved [TabletShortcutAction] to [handlers]; false when the key was of no use there. */
fun dispatchTabletShortcut(action: TabletShortcutAction, handlers: TabletKeyboardShortcutHandlers): Boolean {
    when (action) {
        TabletShortcutAction.NewSession -> handlers.newSession()
        TabletShortcutAction.Search -> handlers.search()
        TabletShortcutAction.OpenYou -> handlers.openYou()
        TabletShortcutAction.ToggleSidebar -> handlers.toggleSidebar()
        TabletShortcutAction.GoBack -> handlers.goBack()
        TabletShortcutAction.ToggleHelp -> handlers.toggleHelp()
        TabletShortcutAction.CloseOrLeave -> handlers.closeOrLeave()
        TabletShortcutAction.PreviousSession -> handlers.previousSession()
        TabletShortcutAction.NextSession -> handlers.nextSession()
        is TabletShortcutAction.AnswerRequest -> return handlers.answerRequest(action.number)
        TabletShortcutAction.StopActiveSession -> handlers.stopActiveSession()
        TabletShortcutAction.FindInSession -> handlers.findInSession()
        TabletShortcutAction.JumpToMessage -> handlers.jumpToMessage()
        TabletShortcutAction.FocusComposer -> handlers.focusComposer()
        TabletShortcutAction.ToggleSideChat -> handlers.toggleSideChat()
        TabletShortcutAction.AddFiles -> handlers.addFiles()
        TabletShortcutAction.OpenAttachMenu -> handlers.openAttachMenu()
        TabletShortcutAction.ToggleTerminal -> handlers.toggleTerminal()
        TabletShortcutAction.NewTerminal -> handlers.newTerminal()
    }
    return true
}

/**
 * Intercepts hardware keyboard shortcuts at the tablet shell root via `onPreviewKeyEvent`.
 * Unmatched events propagate untouched to focused text fields and platform handlers.
 */
fun Modifier.kettuTabletKeyboardShortcuts(
    handlers: TabletKeyboardShortcutHandlers,
    isTyping: () -> Boolean,
): Modifier = onPreviewKeyEvent { event: KeyEvent ->
    if (event.type != KeyEventType.KeyDown) return@onPreviewKeyEvent false
    val action = matchTabletKeyStroke(
        key = event.key,
        isCtrl = event.isCtrlPressed,
        isShift = event.isShiftPressed,
        isAlt = event.isAltPressed,
        isMeta = event.isMetaPressed,
        textInputActive = isTyping(),
    ) ?: return@onPreviewKeyEvent false
    dispatchTabletShortcut(action, handlers)
}

/** Shortcut categories matching Kettu desktop's mobile subset (`g14-tablet/keys.html`). */
enum class TabletShortcutCategory {
    General,
    Sessions,
    Composer,
    Terminal;

    fun localizedTitle(): String = when (this) {
        General -> KettuStrings.t("General")
        Sessions -> KettuStrings.t("Sessions")
        Composer -> KettuStrings.t("Composer")
        Terminal -> KettuStrings.t("Terminal")
    }
}

/** Single row in the hardware keyboard shortcuts reference sheet. */
data class TabletShortcutEntry(
    val category: TabletShortcutCategory,
    val labelKey: String,
    val keys: List<String>,
)

/** Authoritative list of Android tablet hardware keyboard shortcuts (`g14-tablet/keys.html`). */
val TABLET_SHORTCUT_ENTRIES: List<TabletShortcutEntry> = listOf(
    // General
    TabletShortcutEntry(TabletShortcutCategory.General, "New session", listOf("Ctrl", "N")),
    TabletShortcutEntry(TabletShortcutCategory.General, "Search", listOf("Ctrl", "K")),
    TabletShortcutEntry(TabletShortcutCategory.General, "You", listOf("Ctrl", ",")),
    TabletShortcutEntry(TabletShortcutCategory.General, "Toggle sidebar", listOf("Ctrl", "B")),
    TabletShortcutEntry(TabletShortcutCategory.General, "Back", listOf("Alt", "←")),
    TabletShortcutEntry(TabletShortcutCategory.General, "This list", listOf("Ctrl", "/")),
    TabletShortcutEntry(TabletShortcutCategory.General, "Close tab or leave session", listOf("Ctrl", "W")),
    // Sessions
    TabletShortcutEntry(TabletShortcutCategory.Sessions, "Previous session", listOf("Ctrl", "Shift", "[")),
    TabletShortcutEntry(TabletShortcutCategory.Sessions, "Next session", listOf("Ctrl", "Shift", "]")),
    TabletShortcutEntry(TabletShortcutCategory.Sessions, "Answer a request", listOf("1–9")),
    TabletShortcutEntry(TabletShortcutCategory.Sessions, "Stop active session", listOf("Esc")),
    TabletShortcutEntry(TabletShortcutCategory.Sessions, "Find in session", listOf("Ctrl", "F")),
    TabletShortcutEntry(TabletShortcutCategory.Sessions, "Jump to message", listOf("Ctrl", "Shift", "J")),
    // Composer
    TabletShortcutEntry(TabletShortcutCategory.Composer, "Send", listOf("Enter")),
    TabletShortcutEntry(TabletShortcutCategory.Composer, "Send now while running", listOf("Ctrl", "Enter")),
    TabletShortcutEntry(TabletShortcutCategory.Composer, "New line", listOf("Shift", "Enter")),
    TabletShortcutEntry(TabletShortcutCategory.Composer, "Focus composer", listOf("Ctrl", "L")),
    TabletShortcutEntry(TabletShortcutCategory.Composer, "Toggle side chat", listOf("Ctrl", "J")),
    TabletShortcutEntry(TabletShortcutCategory.Composer, "Add files or photos", listOf("Ctrl", "U")),
    TabletShortcutEntry(TabletShortcutCategory.Composer, "Open + menu", listOf("Ctrl", "Shift", "A")),
    // Terminal
    TabletShortcutEntry(TabletShortcutCategory.Terminal, "Show or hide terminal", listOf("Ctrl", "`")),
    TabletShortcutEntry(TabletShortcutCategory.Terminal, "New terminal", listOf("Ctrl", "Shift", "`")),
    TabletShortcutEntry(TabletShortcutCategory.Terminal, "Ask about selection", listOf("Ctrl", "L")),
)

/** Filters [TABLET_SHORTCUT_ENTRIES] by optional category and localized search query. */
fun filterTabletShortcuts(
    query: String,
    selectedCategory: TabletShortcutCategory? = null,
    labelResolver: (String) -> String = { KettuStrings.t(it) },
): Map<TabletShortcutCategory, List<TabletShortcutEntry>> {
    val needle = query.trim().lowercase()
    val filtered = TABLET_SHORTCUT_ENTRIES.filter { entry ->
        if (selectedCategory != null && entry.category != selectedCategory) return@filter false
        if (needle.isEmpty()) return@filter true
        val localized = labelResolver(entry.labelKey).lowercase()
        val raw = entry.labelKey.lowercase()
        val chord = entry.keys.joinToString("+").lowercase()
        localized.contains(needle) || raw.contains(needle) || chord.contains(needle)
    }
    val grouped = LinkedHashMap<TabletShortcutCategory, List<TabletShortcutEntry>>()
    TabletShortcutCategory.entries.forEach { cat ->
        val list = filtered.filter { it.category == cat }
        if (list.isNotEmpty()) grouped[cat] = list
    }
    return grouped
}

/**
 * In-app Android tablet Hardware Keyboard Shortcuts reference sheet (`Ctrl+/`), matching
 * `g14-tablet/keys.html` with search, category filter, and Android keycap chips (`Ctrl`, `Shift`, `Alt`).
 */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun KeyboardShortcutsSheet(
    onDismiss: () -> Unit,
) {
    val colors = Palette.colors
    val sheetState = rememberModalBottomSheetState(skipPartiallyExpanded = true)
    var query by remember { mutableStateOf("") }
    var selectedCategory by remember { mutableStateOf<TabletShortcutCategory?>(null) }

    val grouped = remember(query, selectedCategory) {
        filterTabletShortcuts(query = query, selectedCategory = selectedCategory)
    }

    ModalBottomSheet(
        onDismissRequest = onDismiss,
        sheetState = sheetState,
        sheetMaxWidth = 880.dp,
        containerColor = colors.desk,
        contentColor = colors.ink,
    ) {
        BoxWithConstraints(
            modifier = Modifier
                .fillMaxWidth()
                .navigationBarsPadding()
                .padding(bottom = 16.dp),
        ) {
            val wideSheet = maxWidth >= 660.dp
            Column(
                modifier = Modifier.fillMaxWidth(),
                verticalArrangement = Arrangement.spacedBy(12.dp),
            ) {
                // Header with centered title and trailing Close button
                Box(
                    modifier = Modifier
                        .fillMaxWidth()
                        .padding(horizontal = 20.dp),
                ) {
                    Text(
                        text = KettuStrings.t("Keyboard shortcuts"),
                        style = KettuType.navTitle.copy(fontSize = 20.sp, fontWeight = FontWeight.SemiBold),
                        color = colors.ink,
                        modifier = Modifier.align(Alignment.Center),
                    )
                    Box(
                        modifier = Modifier
                            .align(Alignment.CenterEnd)
                            .size(34.dp)
                            .clip(CircleShape)
                            .background(colors.subtle)
                            .clickable(onClick = onDismiss),
                        contentAlignment = Alignment.Center,
                    ) {
                        KettuIconView(icon = KettuIcon.Close, size = 16.dp, tint = colors.ink2)
                    }
                }

                if (wideSheet) {
                    Row(
                        modifier = Modifier
                            .fillMaxWidth()
                            .heightIn(max = 560.dp)
                            .padding(horizontal = 24.dp),
                        horizontalArrangement = Arrangement.spacedBy(20.dp),
                    ) {
                        Column(
                            modifier = Modifier.width(232.dp),
                            verticalArrangement = Arrangement.spacedBy(6.dp),
                        ) {
                            ShortcutsSearchField(
                                query = query,
                                onQueryChange = { query = it },
                            )
                            Spacer(Modifier.height(4.dp))
                            ShortcutCategoryRow(
                                label = KettuStrings.t("All"),
                                selected = selectedCategory == null,
                                leading = { KettuBrandIcon(size = 18.dp, elevated = false) },
                                onClick = { selectedCategory = null },
                            )
                            TabletShortcutCategory.entries.forEach { category ->
                                ShortcutCategoryRow(
                                    label = category.localizedTitle(),
                                    selected = selectedCategory == category,
                                    leading = {
                                        KettuIconView(
                                            icon = category.icon(),
                                            size = 18.dp,
                                            tint = if (selectedCategory == category) colors.control else colors.iconInk,
                                        )
                                    },
                                    onClick = { selectedCategory = category },
                                )
                            }
                        }

                        ShortcutsGroupList(
                            grouped = grouped,
                            modifier = Modifier
                                .weight(1f)
                                .fillMaxHeight(),
                        )
                    }
                } else {
                    Column(
                        modifier = Modifier
                            .fillMaxWidth()
                            .heightIn(max = 560.dp)
                            .padding(horizontal = 16.dp),
                        verticalArrangement = Arrangement.spacedBy(12.dp),
                    ) {
                        ShortcutsSearchField(
                            query = query,
                            onQueryChange = { query = it },
                        )
                        LazyRow(
                            horizontalArrangement = Arrangement.spacedBy(8.dp),
                            contentPadding = PaddingValues(horizontal = 2.dp),
                        ) {
                            item(key = "cat_all") {
                                ShortcutCategoryChip(
                                    label = KettuStrings.t("All"),
                                    selected = selectedCategory == null,
                                    onClick = { selectedCategory = null },
                                )
                            }
                            items(TabletShortcutCategory.entries, key = { it.name }) { category ->
                                ShortcutCategoryChip(
                                    label = category.localizedTitle(),
                                    selected = selectedCategory == category,
                                    onClick = { selectedCategory = category },
                                )
                            }
                        }
                        ShortcutsGroupList(
                            grouped = grouped,
                            modifier = Modifier
                                .fillMaxWidth()
                                .weight(1f, fill = false),
                        )
                    }
                }
            }
        }
    }
}

@Composable
private fun ShortcutsSearchField(
    query: String,
    onQueryChange: (String) -> Unit,
) {
    val colors = Palette.colors
    val shape = RoundedCornerShape(24.dp)
    Row(
        modifier = Modifier
            .fillMaxWidth()
            .height(44.dp)
            .clip(shape)
            .background(colors.card)
            .border(0.5.dp, colors.line, shape)
            .padding(horizontal = 14.dp),
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(8.dp),
    ) {
        KettuIconView(icon = KettuIcon.Search, size = 16.dp, tint = colors.ink3)
        Box(modifier = Modifier.weight(1f), contentAlignment = Alignment.CenterStart) {
            if (query.isEmpty()) {
                Text(
                    text = KettuStrings.t("Search"),
                    style = KettuType.body.copy(fontSize = 15.sp),
                    color = colors.ink3,
                )
            }
            BasicTextField(
                value = query,
                onValueChange = onQueryChange,
                singleLine = true,
                textStyle = KettuType.body.copy(fontSize = 15.sp, color = colors.ink),
                cursorBrush = SolidColor(colors.control),
                modifier = Modifier.fillMaxWidth(),
            )
        }
        if (query.isNotEmpty()) {
            Box(
                modifier = Modifier
                    .size(22.dp)
                    .clip(CircleShape)
                    .background(colors.subtle)
                    .clickable { onQueryChange("") },
                contentAlignment = Alignment.Center,
            ) {
                KettuIconView(icon = KettuIcon.Close, size = 12.dp, tint = colors.ink2)
            }
        }
    }
}

@Composable
private fun ShortcutCategoryRow(
    label: String,
    selected: Boolean,
    leading: @Composable () -> Unit,
    onClick: () -> Unit,
) {
    val colors = Palette.colors
    Row(
        modifier = Modifier
            .fillMaxWidth()
            .height(46.dp)
            .clip(RoundedCornerShape(23.dp))
            .background(if (selected) colors.primaryBg else Color.Transparent)
            .clickable(onClick = onClick)
            .padding(horizontal = 14.dp),
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(12.dp),
    ) {
        leading()
        Text(
            text = label,
            style = KettuType.button.copy(
                fontWeight = if (selected) FontWeight.SemiBold else FontWeight.Medium,
            ),
            color = if (selected) colors.primaryInk else colors.ink2,
            maxLines = 1,
            overflow = TextOverflow.Ellipsis,
        )
    }
}

@Composable
private fun ShortcutCategoryChip(
    label: String,
    selected: Boolean,
    onClick: () -> Unit,
) {
    val colors = Palette.colors
    Box(
        modifier = Modifier
            .height(34.dp)
            .clip(RoundedCornerShape(17.dp))
            .background(if (selected) colors.primaryBg else colors.card)
            .border(
                width = 0.5.dp,
                color = if (selected) colors.control.copy(alpha = 0.35f) else colors.line,
                shape = RoundedCornerShape(17.dp),
            )
            .clickable(onClick = onClick)
            .padding(horizontal = 14.dp),
        contentAlignment = Alignment.Center,
    ) {
        Text(
            text = label,
            style = KettuType.pill.copy(
                fontWeight = if (selected) FontWeight.SemiBold else FontWeight.Medium,
            ),
            color = if (selected) colors.primaryInk else colors.ink2,
        )
    }
}

@Composable
private fun ShortcutsGroupList(
    grouped: Map<TabletShortcutCategory, List<TabletShortcutEntry>>,
    modifier: Modifier = Modifier,
) {
    val colors = Palette.colors
    if (grouped.isEmpty()) {
        Box(
            modifier = modifier.padding(24.dp),
            contentAlignment = Alignment.Center,
        ) {
            Text(
                text = KettuStrings.t("No matching shortcuts"),
                style = KettuType.body,
                color = colors.ink3,
            )
        }
        return
    }
    LazyColumn(
        modifier = modifier,
        verticalArrangement = Arrangement.spacedBy(16.dp),
        contentPadding = PaddingValues(bottom = 12.dp),
    ) {
        grouped.forEach { (category, entries) ->
            item(key = "group_${category.name}") {
                Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
                    Text(
                        text = category.localizedTitle(),
                        style = KettuType.section.copy(fontWeight = FontWeight.SemiBold),
                        color = colors.primaryInk,
                        modifier = Modifier.padding(horizontal = 6.dp),
                    )
                    val cardShape = RoundedCornerShape(20.dp)
                    Column(
                        modifier = Modifier
                            .fillMaxWidth()
                            .clip(cardShape)
                            .background(colors.card)
                            .border(0.5.dp, colors.line, cardShape),
                    ) {
                        entries.forEachIndexed { index, entry ->
                            if (index > 0) {
                                HorizontalDivider(
                                    thickness = 0.5.dp,
                                    color = colors.line,
                                    modifier = Modifier.padding(start = 18.dp),
                                )
                            }
                            Row(
                                modifier = Modifier
                                    .fillMaxWidth()
                                    .heightIn(min = 48.dp)
                                    .padding(horizontal = 18.dp, vertical = 8.dp),
                                verticalAlignment = Alignment.CenterVertically,
                                horizontalArrangement = Arrangement.spacedBy(12.dp),
                            ) {
                                Text(
                                    text = KettuStrings.t(entry.labelKey),
                                    style = KettuType.body.copy(fontSize = 15.sp),
                                    color = colors.ink,
                                    maxLines = 1,
                                    overflow = TextOverflow.Ellipsis,
                                    modifier = Modifier.weight(1f),
                                )
                                Row(
                                    verticalAlignment = Alignment.CenterVertically,
                                    horizontalArrangement = Arrangement.spacedBy(4.dp),
                                ) {
                                    entry.keys.forEachIndexed { capIdx, cap ->
                                        if (capIdx > 0) {
                                            Text(
                                                text = "+",
                                                style = KettuType.facts,
                                                color = colors.ink3,
                                            )
                                        }
                                        TabletKeyCap(label = cap)
                                    }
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
private fun TabletKeyCap(label: String) {
    val colors = Palette.colors
    val shape = RoundedCornerShape(8.dp)
    Box(
        modifier = Modifier
            .widthIn(min = 28.dp)
            .height(28.dp)
            .clip(shape)
            .background(colors.subtle)
            .border(0.5.dp, colors.line, shape)
            .padding(horizontal = 8.dp),
        contentAlignment = Alignment.Center,
    ) {
        Text(
            text = label,
            style = KettuType.code.copy(fontSize = 12.5.sp, fontWeight = FontWeight.Medium),
            color = colors.ink,
            maxLines = 1,
        )
    }
}

private fun TabletShortcutCategory.icon(): KettuIcon = when (this) {
    TabletShortcutCategory.General -> KettuIcon.Apps
    TabletShortcutCategory.Sessions -> KettuIcon.Sessions
    TabletShortcutCategory.Composer -> KettuIcon.Keyboard
    TabletShortcutCategory.Terminal -> KettuIcon.Terminal
}
