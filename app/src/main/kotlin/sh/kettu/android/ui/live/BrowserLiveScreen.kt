package cn.sparkon.tutti.ui.live

import android.content.Intent
import android.net.Uri
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.gestures.detectTapGestures
import androidx.compose.foundation.horizontalScroll
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.BoxWithConstraints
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
import androidx.compose.material3.DropdownMenu
import androidx.compose.material3.DropdownMenuItem
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.Text
import androidx.compose.material3.rememberModalBottomSheetState
import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.rememberUpdatedState
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.alpha
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.SolidColor
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.platform.LocalClipboardManager
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.AnnotatedString
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.input.ImeAction
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import kotlinx.coroutines.delay
import cn.sparkon.tutti.app.AppModel
import cn.sparkon.tutti.app.HostModel
import cn.sparkon.tutti.app.KettuStrings
import cn.sparkon.tutti.app.SessionRef
import cn.sparkon.tutti.theme.KettuIcon
import cn.sparkon.tutti.theme.KettuIconView
import cn.sparkon.tutti.theme.KettuMonoFont
import cn.sparkon.tutti.theme.KettuType
import cn.sparkon.tutti.theme.Palette
import cn.sparkon.tutti.ui.common.KettuButton
import cn.sparkon.tutti.ui.common.KettuButtonStyle
import cn.sparkon.tutti.ui.common.KettuCard
import cn.sparkon.tutti.ui.common.KettuGlassStyle
import cn.sparkon.tutti.ui.common.KettuTag
import cn.sparkon.tutti.ui.common.ModalBottomSheet
import cn.sparkon.tutti.ui.common.SiteIconBadge
import cn.sparkon.tutti.ui.common.kettuGlass
import cn.sparkon.tutti.ui.main.RegisterTabletWorkbenchHeader
import cn.sparkon.tutti.ui.main.SecondaryTopBar
import cn.sparkon.tutti.ui.main.TabletWorkbenchHeaderAction
import sh.kettu.kit.model.BrowserPageSizePreset
import sh.kettu.kit.model.BrowserViewportFit
import sh.kettu.kit.model.SessionBrowserTab
import sh.kettu.kit.model.answerSurfaceAsk
import sh.kettu.kit.model.browserBack
import sh.kettu.kit.model.browserForward
import sh.kettu.kit.model.browserNavigate
import sh.kettu.kit.model.browserNewTab
import sh.kettu.kit.model.browserReload
import sh.kettu.kit.model.browserSelectTab
import sh.kettu.kit.model.browserSetPageSize

// ============================================================================
// Dedicated Live Browser Page (D4 / `g6-live` & iOS PR #222 BrowserLiveView)
// ============================================================================

/**
 * Dedicated session Browser live surface:
 * - Unified `.ptabs` tab bar with 3x3 [TurnDots] markers for agent/ask control
 * - Tab count pill -> All Tabs modal sheet, `+` New tab, `•••` menu (Page size, Reload, Reference, Open, Copy, Revoke, Close)
 * - Back/Forward/Address/Reload toolbar (dimmed while agent controls)
 * - Purple Ask banner when agent requests user action (e.g. sign-in / 2FA)
 * - Scaled viewport stage on [SurfaceDiagonalTray] with [SurfaceInnerGlow], [AgentPointerBadge], tap-guard bubble
 * - Separated `Stop` and `Take over` / `Hand back` [SurfaceOperatorCard].
 */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun BrowserLiveScreen(
    app: AppModel,
    host: HostModel,
    sessionRef: SessionRef,
    onBack: () -> Unit,
    embedded: Boolean = false,
) {
    val colors = Palette.colors
    val context = LocalContext.current
    val clipboard = LocalClipboardManager.current
    val scope = rememberCoroutineScope()

    val hostUi by host.state.collectAsState()
    val session = remember(host.id, sessionRef.sessionId) { host.sessionModel(sessionRef.sessionId) }
    val sessionUi by session.state.collectAsState()
    val summary = remember(hostUi.sessions, sessionRef.sessionId) {
        hostUi.sessions.firstOrNull { it.id == sessionRef.sessionId }
    }
    val agentName = remember(summary?.agentId, sessionUi.summary?.agentId, hostUi.agents) {
        hostUi.agentName(summary?.agentId ?: sessionUi.summary?.agentId)
    }
    val subtitle = remember(summary?.folder, hostUi.name) {
        summary?.folder?.let { hostUi.projectName(it) }?.takeIf { it.isNotBlank() } ?: hostUi.name
    }

    var localTabs by remember(host, sessionRef.sessionId) {
        mutableStateOf(hostUi.browserTabsBySession[sessionRef.sessionId].orEmpty())
    }
    val liveTabs = hostUi.browserTabsBySession[sessionRef.sessionId]
    val tabs = remember(liveTabs, localTabs) {
        if (!liveTabs.isNullOrEmpty()) liveTabs else localTabs
    }

    var selectedTabId by remember(host, sessionRef.sessionId) { mutableStateOf<String?>(null) }
    val activeTab = remember(tabs, selectedTabId) {
        tabs.firstOrNull { it.id == selectedTabId }
            ?: tabs.firstOrNull { it.active }
            ?: tabs.firstOrNull()
    }

    val controlController = remember(host, sessionRef.sessionId) {
        BrowserLiveControlController(
            scope = scope,
            api = HostClientBrowserLiveControlApi(host.client, sessionRef.sessionId),
            onTabsRefreshed = { localTabs = it },
            onError = { app.showToast(it) },
        )
    }
    DisposableEffect(controlController) {
        onDispose { controlController.dispose() }
    }
    val controlState by controlController.state.collectAsState()
    val busy = controlState.busy

    var addressDraft by remember(activeTab?.id, activeTab?.url) {
        mutableStateOf(activeTab?.shortAddress ?: activeTab?.url.orEmpty())
    }
    var pageSizePreset by remember(activeTab?.id, activeTab?.viewport) {
        mutableStateOf(BrowserPageSizePreset.fromViewport(activeTab?.viewport))
    }
    var showTapGuard by remember { mutableStateOf(false) }
    var showAllTabsSheet by remember { mutableStateOf(false) }
    var moreMenuOpen by remember { mutableStateOf(false) }

    LaunchedEffect(controlController) {
        controlController.refreshTabs()
    }

    LaunchedEffect(controlController, tabs) {
        controlController.reconcileTabs(tabs)
    }

    LaunchedEffect(showTapGuard) {
        if (showTapGuard) {
            delay(2200)
            showTapGuard = false
        }
    }

    val activeControl = activeTab?.let(controlState::resolveControl) ?: SurfaceControlState.IDLE
    val agentOperating = activeControl == SurfaceControlState.AGENT

    fun runBrowserRpc(block: suspend () -> Unit) {
        controlController.runRpc(block)
    }

    fun normalizeUrl(raw: String): String {
        val trimmed = raw.trim()
        if (trimmed.isEmpty()) return ""
        return if (trimmed.startsWith("http://", ignoreCase = true) || trimmed.startsWith("https://", ignoreCase = true)) {
            trimmed
        } else {
            "https://$trimmed"
        }
    }

    val activeTabMenu: @Composable () -> Unit = {
        activeTab?.let { tab ->
            BrowserTabMenu(
                expanded = moreMenuOpen,
                tab = tab,
                agentName = agentName,
                currentPreset = pageSizePreset,
                onDismiss = { moreMenuOpen = false },
                onSelectPreset = { preset ->
                    pageSizePreset = preset
                    runBrowserRpc { host.client.browserSetPageSize(sessionRef.sessionId, tab.id, preset) }
                },
                onReload = { runBrowserRpc { host.client.browserReload(sessionRef.sessionId, tab.id) } },
                onReference = {
                    session.referenceBrowserTab(tab)
                    app.showToast(KettuStrings.t("Referenced in conversation"))
                },
                onOpenExternal = {
                    tab.webUrl?.let { url ->
                        runCatching { context.startActivity(Intent(Intent.ACTION_VIEW, Uri.parse(url))) }
                    }
                },
                onCopyLink = {
                    val link = tab.webUrl ?: tab.url
                    if (link.isNotEmpty()) {
                        clipboard.setText(AnnotatedString(link))
                        app.showToast(KettuStrings.t("Link copied"))
                    }
                },
                onRevoke = {
                    controlController.revokeAccess(tab.id)
                },
                onCloseTab = {
                    controlController.closeTab(tab.id)
                },
            )
        }
    }

    val newTabActionState = rememberUpdatedState<() -> Unit>({
        runBrowserRpc { host.client.browserNewTab(sessionRef.sessionId) }
    })
    val activeTabMenuState = rememberUpdatedState(activeTabMenu)
    val stableActiveTabMenu: @Composable () -> Unit = remember {
        { if (moreMenuOpen) activeTabMenuState.value() }
    }
    val hasActiveTab = activeTab != null
    val newTabLabel = KettuStrings.t("New tab")
    val moreLabel = KettuStrings.t("More")
    val embeddedHeaderActions = remember(hasActiveTab, newTabLabel, moreLabel) {
        buildList {
            add(
                TabletWorkbenchHeaderAction(
                    id = "browser_new_tab",
                    icon = KettuIcon.Plus,
                    contentDescription = newTabLabel,
                    onClick = { newTabActionState.value() },
                ),
            )
            if (hasActiveTab) {
                add(
                    TabletWorkbenchHeaderAction(
                        id = "browser_more",
                        icon = KettuIcon.More,
                        contentDescription = moreLabel,
                        onClick = { moreMenuOpen = true },
                        menuContent = stableActiveTabMenu,
                    ),
                )
            }
        }
    }

    RegisterTabletWorkbenchHeader(
        enabled = embedded,
        subtitle = subtitle,
        actions = embeddedHeaderActions,
    )

    Column(
        modifier = Modifier
            .fillMaxSize()
            .background(colors.app)
            .navigationBarsPadding()
            .imePadding(),
    ) {
        if (!embedded) {
            SecondaryTopBar(
                title = KettuStrings.t("Browser"),
                subtitle = subtitle,
                onBack = onBack,
                trailing = {
                    Row(horizontalArrangement = Arrangement.spacedBy(6.dp), verticalAlignment = Alignment.CenterVertically) {
                        if (tabs.isNotEmpty()) {
                            Box(
                                modifier = Modifier
                                    .height(34.dp)
                                    .clip(RoundedCornerShape(10.dp))
                                    .background(colors.card)
                                    .border(0.5.dp, colors.line, RoundedCornerShape(10.dp))
                                    .clickable { showAllTabsSheet = true }
                                    .padding(horizontal = 10.dp),
                                contentAlignment = Alignment.Center,
                            ) {
                                Text(
                                    text = tabs.size.toString(),
                                    style = KettuType.tag.copy(fontWeight = FontWeight.SemiBold),
                                    color = colors.ink,
                                )
                            }
                        }
                        Box(
                            modifier = Modifier
                                .size(34.dp)
                                .clip(CircleShape)
                                .background(colors.card)
                                .border(0.5.dp, colors.line, CircleShape)
                                .clickable { runBrowserRpc { host.client.browserNewTab(sessionRef.sessionId) } },
                            contentAlignment = Alignment.Center,
                        ) {
                            KettuIconView(icon = KettuIcon.Plus, size = 16.dp, tint = colors.ink)
                        }
                        if (activeTab != null) {
                            Box {
                                Box(
                                    modifier = Modifier
                                        .size(34.dp)
                                        .clip(CircleShape)
                                        .background(colors.card)
                                        .border(0.5.dp, colors.line, CircleShape)
                                        .clickable { moreMenuOpen = true },
                                    contentAlignment = Alignment.Center,
                                ) {
                                    KettuIconView(icon = KettuIcon.More, size = 17.dp, tint = colors.ink)
                                }
                                activeTabMenu()
                            }
                        }
                    }
                },
            )
        }

        if (tabs.isEmpty()) {
            // Empty state: No page open
            Box(
                modifier = Modifier
                    .weight(1f)
                    .fillMaxWidth()
                    .padding(28.dp),
                contentAlignment = Alignment.Center,
            ) {
                Column(
                    horizontalAlignment = Alignment.CenterHorizontally,
                    verticalArrangement = Arrangement.spacedBy(10.dp),
                ) {
                    Box(
                        modifier = Modifier
                            .size(56.dp)
                            .clip(RoundedCornerShape(16.dp))
                            .background(colors.card)
                            .border(0.5.dp, colors.line, RoundedCornerShape(16.dp)),
                        contentAlignment = Alignment.Center,
                    ) {
                        KettuIconView(icon = KettuIcon.Browser, size = 26.dp, tint = colors.ink2)
                    }
                    Text(text = KettuStrings.t("No page open"), style = KettuType.navTitle, color = colors.ink)
                    Text(
                        text = KettuStrings.tf(
                            "Pages %@ opens in this session show here live, or open one yourself.",
                            agentName,
                        ),
                        style = KettuType.facts,
                        color = colors.ink3,
                        textAlign = TextAlign.Center,
                    )
                    Spacer(Modifier.height(4.dp))
                    KettuButton(
                        text = KettuStrings.t("Open a blank tab"),
                        icon = KettuIcon.Plus,
                        style = KettuButtonStyle.Primary,
                        enabled = !busy,
                        onClick = { runBrowserRpc { host.client.browserNewTab(sessionRef.sessionId) } },
                    )
                }
            }
        } else {
            // Horizontal .ptabs tab strip
            Row(
                modifier = Modifier
                    .fillMaxWidth()
                    .background(colors.app)
                    .horizontalScroll(rememberScrollState())
                    .padding(horizontal = 12.dp, vertical = 6.dp),
                horizontalArrangement = Arrangement.spacedBy(6.dp),
                verticalAlignment = Alignment.CenterVertically,
            ) {
                if (embedded) {
                    Box(
                        modifier = Modifier
                            .height(30.dp)
                            .clip(RoundedCornerShape(9.dp))
                            .background(colors.card)
                            .border(0.5.dp, colors.line, RoundedCornerShape(9.dp))
                            .clickable { showAllTabsSheet = true }
                            .padding(horizontal = 9.dp),
                        contentAlignment = Alignment.Center,
                    ) {
                        Text(
                            text = tabs.size.toString(),
                            style = KettuType.tag.copy(fontWeight = FontWeight.SemiBold),
                            color = colors.ink,
                        )
                    }
                }
                tabs.forEach { tab ->
                    val isSel = tab.id == activeTab?.id
                    SurfaceTabPill(
                        label = tab.displayName,
                        selected = isSel,
                        control = controlState.resolveControl(tab),
                        kindIcon = KettuIcon.Globe,
                        faviconUrl = tab.webUrl,
                        onClick = {
                            selectedTabId = tab.id
                            runBrowserRpc { host.client.browserSelectTab(sessionRef.sessionId, tab.id) }
                        },
                        onClose = if (tabs.size > 1) {
                            { controlController.closeTab(tab.id) }
                        } else {
                            null
                        },
                    )
                }
            }

            // Address & navigation bar (dimmed when agent is actively operating)
            val tab = activeTab!!
            Row(
                modifier = Modifier
                    .fillMaxWidth()
                    .background(colors.app)
                    .padding(horizontal = 12.dp, vertical = 6.dp)
                    .alpha(if (agentOperating) 0.55f else 1f),
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.spacedBy(6.dp),
            ) {
                BrowserNavIconButton(
                    icon = KettuIcon.ArrowLeft,
                    enabled = !agentOperating && tab.canGoBack != false,
                    onClick = { runBrowserRpc { host.client.browserBack(sessionRef.sessionId, tab.id) } },
                )
                BrowserNavIconButton(
                    icon = KettuIcon.ArrowRight,
                    enabled = !agentOperating && tab.canGoForward == true,
                    onClick = { runBrowserRpc { host.client.browserForward(sessionRef.sessionId, tab.id) } },
                )
                Row(
                    modifier = Modifier
                        .weight(1f)
                        .height(34.dp)
                        .clip(RoundedCornerShape(10.dp))
                        .background(colors.subtle)
                        .border(0.5.dp, colors.line, RoundedCornerShape(10.dp))
                        .padding(horizontal = 10.dp),
                    verticalAlignment = Alignment.CenterVertically,
                    horizontalArrangement = Arrangement.spacedBy(6.dp),
                ) {
                    KettuIconView(
                        icon = if (tab.url.startsWith("https://")) KettuIcon.Lock else KettuIcon.Globe,
                        size = 13.dp,
                        tint = colors.ink3,
                    )
                    BasicTextField(
                        value = addressDraft,
                        onValueChange = { addressDraft = it },
                        enabled = !agentOperating,
                        singleLine = true,
                        textStyle = KettuType.facts.copy(color = colors.ink),
                        cursorBrush = SolidColor(colors.control),
                        keyboardOptions = KeyboardOptions(imeAction = ImeAction.Go),
                        keyboardActions = KeyboardActions(
                            onGo = {
                                val target = normalizeUrl(addressDraft)
                                if (target.isNotEmpty()) {
                                    runBrowserRpc { host.client.browserNavigate(sessionRef.sessionId, tab.id, target) }
                                }
                            },
                        ),
                        modifier = Modifier.weight(1f),
                    )
                }
                BrowserNavIconButton(
                    icon = KettuIcon.Refresh,
                    enabled = !agentOperating,
                    onClick = { runBrowserRpc { host.client.browserReload(sessionRef.sessionId, tab.id) } },
                )
            }

            // Purple Ask prompt banner when agent paused for user input
            val askPrompt = tab.asks
            if (activeControl == SurfaceControlState.ASKS && askPrompt != null) {
                Row(
                    modifier = Modifier
                        .fillMaxWidth()
                        .padding(horizontal = 12.dp, vertical = 4.dp)
                        .clip(RoundedCornerShape(12.dp))
                        .background(colors.paneAsks.copy(alpha = 0.12f))
                        .border(0.5.dp, colors.paneAsks.copy(alpha = 0.35f), RoundedCornerShape(12.dp))
                        .padding(horizontal = 12.dp, vertical = 9.dp),
                    verticalAlignment = Alignment.CenterVertically,
                    horizontalArrangement = Arrangement.spacedBy(8.dp),
                ) {
                    TurnDots(size = 13.dp, color = colors.paneAsks, animated = true)
                    Column(modifier = Modifier.weight(1f)) {
                        Text(
                            text = askPrompt.title,
                            style = KettuType.facts.copy(fontWeight = FontWeight.SemiBold),
                            color = colors.paneAsksInk,
                        )
                        askPrompt.reason?.takeIf { it.isNotBlank() }?.let { reason ->
                            Text(text = reason, style = KettuType.tag, color = colors.ink2)
                        }
                    }
                }
            }

            // Scaled browser viewport stage on diagonal hatched tray
            SurfaceDiagonalTray(
                modifier = Modifier
                    .weight(1f)
                    .fillMaxWidth(),
            ) {
                BoxWithConstraints(
                    modifier = Modifier
                        .fillMaxSize()
                        .padding(horizontal = 16.dp, vertical = 14.dp),
                    contentAlignment = Alignment.Center,
                ) {
                    val vpW = (tab.viewport?.width ?: pageSizePreset.width).toDouble()
                    val vpH = (tab.viewport?.height ?: pageSizePreset.height).toDouble()
                    val availW = (maxWidth.value - 8.0).coerceAtLeast(160.0)
                    val availH = (maxHeight.value - 42.0).coerceAtLeast(180.0)
                    val fit = BrowserViewportFit.fit(vpW, vpH, availW, availH)

                    Column(
                        horizontalAlignment = Alignment.CenterHorizontally,
                        verticalArrangement = Arrangement.spacedBy(10.dp),
                    ) {
                        SurfaceInnerGlow(
                            control = activeControl,
                            cornerRadius = 14.dp,
                            modifier = Modifier
                                .width(fit.width.dp)
                                .height(fit.height.dp)
                                .pointerInput(activeControl, tab.id) {
                                    detectTapGestures {
                                        if (activeControl == SurfaceControlState.AGENT) {
                                            showTapGuard = true
                                        }
                                    }
                                },
                        ) {
                            Box(
                                modifier = Modifier
                                    .fillMaxSize()
                                    .background(colors.card)
                                    .padding(18.dp),
                            ) {
                                Column(
                                    modifier = Modifier.align(Alignment.Center),
                                    horizontalAlignment = Alignment.CenterHorizontally,
                                    verticalArrangement = Arrangement.spacedBy(10.dp),
                                ) {
                                    SiteIconBadge(
                                        url = tab.webUrl,
                                        size = 42.dp,
                                        cornerRadius = 11.dp,
                                        fallbackIcon = KettuIcon.Browser,
                                        fallbackTint = colors.control,
                                    )
                                    Text(
                                        text = tab.displayName,
                                        style = KettuType.navTitle,
                                        color = colors.ink,
                                        textAlign = TextAlign.Center,
                                        maxLines = 2,
                                        overflow = TextOverflow.Ellipsis,
                                    )
                                    if (tab.shortAddress.isNotEmpty()) {
                                        Text(
                                            text = tab.shortAddress,
                                            fontFamily = KettuMonoFont,
                                            fontSize = 11.5.sp,
                                            color = colors.ink3,
                                            maxLines = 1,
                                            overflow = TextOverflow.Ellipsis,
                                        )
                                    }
                                    if (tab.released) {
                                        KettuTag(
                                            text = KettuStrings.t("Tab sleeping to save memory"),
                                            color = colors.ink2,
                                            background = colors.subtle,
                                        )
                                    } else if (tab.loading == true) {
                                        Row(
                                            verticalAlignment = Alignment.CenterVertically,
                                            horizontalArrangement = Arrangement.spacedBy(6.dp),
                                        ) {
                                            TurnDots(size = 12.dp, color = colors.control, animated = true)
                                            Text(text = KettuStrings.t("Loading…"), style = KettuType.tag, color = colors.ink3)
                                        }
                                    } else if (activeControl == SurfaceControlState.YOU) {
                                        KettuTag(
                                            text = KettuStrings.t("Interactive control active on host"),
                                            color = colors.paneYouInk,
                                            background = colors.paneYou.copy(alpha = 0.14f),
                                        )
                                    }
                                    if (tab.webUrl != null && activeControl != SurfaceControlState.AGENT) {
                                        KettuButton(
                                            text = KettuStrings.t("Open on this device"),
                                            icon = KettuIcon.External,
                                            style = KettuButtonStyle.Subtle,
                                            compact = true,
                                            onClick = {
                                                runCatching {
                                                    context.startActivity(Intent(Intent.ACTION_VIEW, Uri.parse(tab.webUrl)))
                                                }
                                            },
                                        )
                                    }
                                }

                                if (activeControl == SurfaceControlState.AGENT) {
                                    AgentPointerBadge(
                                        agentName = agentName,
                                        modifier = Modifier
                                            .align(Alignment.BottomEnd)
                                            .padding(6.dp),
                                    )
                                }
                            }
                        }

                        // Viewport size + scale badge (e.g. `390 × 844 · 64%`)
                        Row(
                            modifier = Modifier
                                .clip(CircleShape)
                                .background(colors.card.copy(alpha = 0.9f))
                                .border(0.5.dp, colors.line, CircleShape)
                                .padding(horizontal = 10.dp, vertical = 4.dp),
                            verticalAlignment = Alignment.CenterVertically,
                            horizontalArrangement = Arrangement.spacedBy(5.dp),
                        ) {
                            val sizeIcon = when (pageSizePreset) {
                                BrowserPageSizePreset.PHONE -> KettuIcon.Phone
                                BrowserPageSizePreset.TABLET -> KettuIcon.Tablet
                                BrowserPageSizePreset.DESKTOP -> KettuIcon.Computer
                            }
                            KettuIconView(icon = sizeIcon, size = 12.dp, tint = colors.ink3)
                            Text(
                                text = "${vpW.toInt()} × ${vpH.toInt()} · ${fit.percent}%",
                                fontFamily = KettuMonoFont,
                                fontSize = 11.sp,
                                color = colors.ink3,
                            )
                        }
                    }

                    SurfaceTapGuardBubble(
                        visible = showTapGuard,
                        message = KettuStrings.t("Take over to tap and type here yourself"),
                        modifier = Modifier
                            .align(Alignment.BottomCenter)
                            .padding(bottom = 12.dp),
                    )
                }
            }

            // Bottom operator control card (separated Stop + Take over / Skip + Done / Hand back)
            SurfaceOperatorCard(
                control = activeControl,
                title = when (activeControl) {
                    SurfaceControlState.AGENT -> KettuStrings.tf("%@ is using this tab", agentName)
                    SurfaceControlState.ASKS -> tab.asks?.title ?: KettuStrings.tf("%@ needs you on this tab", agentName)
                    SurfaceControlState.YOU -> KettuStrings.t("You're using this tab")
                    SurfaceControlState.IDLE -> ""
                },
                subtitle = when (activeControl) {
                    SurfaceControlState.AGENT -> KettuStrings.t("Take over to tap and type here yourself")
                    SurfaceControlState.ASKS -> tab.asks?.reason ?: KettuStrings.t("Finish the step, then tap Done")
                    SurfaceControlState.YOU -> KettuStrings.t("Tap Hand back when you're ready for the agent to continue")
                    SurfaceControlState.IDLE -> ""
                },
                busy = busy,
                onStop = {
                    session.stopTurn()
                    controlController.revokeAccess(tab.id)
                },
                onTakeOver = {
                    controlController.takeOver(tab.id)
                },
                onHandBack = {
                    controlController.handBack(tab.id)
                },
                onSkip = tab.asks?.entryId?.let { entryId ->
                    { runBrowserRpc { host.client.answerSurfaceAsk(sessionRef.sessionId, entryId, done = false) } }
                },
                onDone = tab.asks?.entryId?.let { entryId ->
                    { runBrowserRpc { host.client.answerSurfaceAsk(sessionRef.sessionId, entryId, done = true) } }
                },
            )
        }
    }

    if (showAllTabsSheet) {
        ModalBottomSheet(
            onDismissRequest = { showAllTabsSheet = false },
            sheetState = rememberModalBottomSheetState(skipPartiallyExpanded = true),
            containerColor = colors.card,
        ) {
            BrowserAllTabsSheet(
                tabs = tabs,
                selectedTabId = activeTab?.id,
                resolveControl = controlState::resolveControl,
                onSelect = { tab ->
                    selectedTabId = tab.id
                    showAllTabsSheet = false
                    runBrowserRpc { host.client.browserSelectTab(sessionRef.sessionId, tab.id) }
                },
                onCloseTab = { tab ->
                    controlController.closeTab(tab.id)
                },
                onNewTab = {
                    showAllTabsSheet = false
                    runBrowserRpc { host.client.browserNewTab(sessionRef.sessionId) }
                },
            )
        }
    }
}

@Composable
private fun BrowserNavIconButton(
    icon: KettuIcon,
    enabled: Boolean,
    onClick: () -> Unit,
) {
    val colors = Palette.colors
    Box(
        modifier = Modifier
            .size(32.dp)
            .clip(RoundedCornerShape(9.dp))
            .clickable(enabled = enabled, onClick = onClick),
        contentAlignment = Alignment.Center,
    ) {
        KettuIconView(
            icon = icon,
            size = 17.dp,
            tint = if (enabled) colors.ink else colors.disabled,
        )
    }
}

@Composable
private fun BrowserTabMenu(
    expanded: Boolean,
    tab: SessionBrowserTab,
    agentName: String,
    currentPreset: BrowserPageSizePreset,
    onDismiss: () -> Unit,
    onSelectPreset: (BrowserPageSizePreset) -> Unit,
    onReload: () -> Unit,
    onReference: () -> Unit,
    onOpenExternal: () -> Unit,
    onCopyLink: () -> Unit,
    onRevoke: () -> Unit,
    onCloseTab: () -> Unit,
) {
    val colors = Palette.colors
    DropdownMenu(
        expanded = expanded,
        onDismissRequest = onDismiss,
        modifier = Modifier.background(colors.card),
    ) {
        BrowserPageSizePreset.entries.forEach { preset ->
            val label = when (preset) {
                BrowserPageSizePreset.DESKTOP -> KettuStrings.t("Desktop")
                BrowserPageSizePreset.TABLET -> KettuStrings.t("Tablet")
                BrowserPageSizePreset.PHONE -> KettuStrings.t("Phone")
            }
            DropdownMenuItem(
                text = { Text("$label (${preset.dimensionsText})", style = KettuType.body, color = colors.ink) },
                leadingIcon = {
                    KettuIconView(
                        icon = if (preset == currentPreset) KettuIcon.Check else KettuIcon.Computer,
                        size = 16.dp,
                        tint = if (preset == currentPreset) colors.control else colors.iconInk,
                    )
                },
                onClick = { onDismiss(); onSelectPreset(preset) },
            )
        }
        HorizontalDivider(thickness = 0.5.dp, color = colors.lineSubtle)
        DropdownMenuItem(
            text = { Text(KettuStrings.t("Reload"), style = KettuType.body, color = colors.ink) },
            leadingIcon = { KettuIconView(icon = KettuIcon.Refresh, size = 16.dp, tint = colors.iconInk) },
            onClick = { onDismiss(); onReload() },
        )
        DropdownMenuItem(
            text = { Text(KettuStrings.t("Reference in conversation"), style = KettuType.body, color = colors.ink) },
            leadingIcon = { KettuIconView(icon = KettuIcon.At, size = 16.dp, tint = colors.control) },
            onClick = { onDismiss(); onReference() },
        )
        if (tab.webUrl != null) {
            DropdownMenuItem(
                text = { Text(KettuStrings.t("Open in browser"), style = KettuType.body, color = colors.ink) },
                leadingIcon = { KettuIconView(icon = KettuIcon.External, size = 16.dp, tint = colors.iconInk) },
                onClick = { onDismiss(); onOpenExternal() },
            )
            DropdownMenuItem(
                text = { Text(KettuStrings.t("Copy link"), style = KettuType.body, color = colors.ink) },
                leadingIcon = { KettuIconView(icon = KettuIcon.Copy, size = 16.dp, tint = colors.iconInk) },
                onClick = { onDismiss(); onCopyLink() },
            )
        }
        if (tab.allowed && tab.by == SessionBrowserTab.Opener.USER) {
            DropdownMenuItem(
                text = { Text(KettuStrings.tf("Stop %@ using it", agentName), style = KettuType.body, color = colors.warning) },
                leadingIcon = { KettuIconView(icon = KettuIcon.Stop, size = 16.dp, tint = colors.warning) },
                onClick = { onDismiss(); onRevoke() },
            )
        }
        HorizontalDivider(thickness = 0.5.dp, color = colors.lineSubtle)
        DropdownMenuItem(
            text = { Text(KettuStrings.t("Close tab"), style = KettuType.body, color = colors.dangerStrong) },
            leadingIcon = { KettuIconView(icon = KettuIcon.Close, size = 16.dp, tint = colors.dangerStrong) },
            onClick = { onDismiss(); onCloseTab() },
        )
    }
}

@Composable
private fun BrowserAllTabsSheet(
    tabs: List<SessionBrowserTab>,
    selectedTabId: String?,
    resolveControl: (SessionBrowserTab) -> SurfaceControlState,
    onSelect: (SessionBrowserTab) -> Unit,
    onCloseTab: (SessionBrowserTab) -> Unit,
    onNewTab: () -> Unit,
) {
    val colors = Palette.colors
    Column(
        modifier = Modifier
            .fillMaxWidth()
            .padding(horizontal = 16.dp, vertical = 10.dp),
        verticalArrangement = Arrangement.spacedBy(10.dp),
    ) {
        Row(verticalAlignment = Alignment.CenterVertically) {
            Text(
                text = KettuStrings.tf("%lld tabs", tabs.size),
                style = KettuType.navTitle,
                color = colors.ink,
                modifier = Modifier.weight(1f),
            )
            KettuButton(
                text = KettuStrings.t("New tab"),
                icon = KettuIcon.Plus,
                style = KettuButtonStyle.Subtle,
                compact = true,
                onClick = onNewTab,
            )
        }
        LazyColumn(
            modifier = Modifier.fillMaxWidth().height(340.dp),
            contentPadding = PaddingValues(bottom = 16.dp),
            verticalArrangement = Arrangement.spacedBy(8.dp),
        ) {
            items(tabs, key = { it.id }) { tab ->
                val control = resolveControl(tab)
                val selected = tab.id == selectedTabId
                KettuCard(
                    modifier = Modifier
                        .fillMaxWidth()
                        .border(
                            if (selected) 1.dp else 0.dp,
                            if (selected) colors.control else colors.lineSubtle,
                            RoundedCornerShape(14.dp),
                        )
                        .clickable { onSelect(tab) },
                    padding = PaddingValues(12.dp),
                ) {
                    Row(
                        verticalAlignment = Alignment.CenterVertically,
                        horizontalArrangement = Arrangement.spacedBy(10.dp),
                    ) {
                        when (control) {
                            SurfaceControlState.AGENT -> TurnDots(size = 15.dp, color = colors.paneAgent)
                            SurfaceControlState.ASKS -> TurnDots(size = 15.dp, color = colors.paneAsks)
                            else -> SiteIconBadge(
                                url = tab.webUrl,
                                size = 24.dp,
                                cornerRadius = 6.dp,
                                fallbackIcon = KettuIcon.Browser,
                                fallbackTint = if (control == SurfaceControlState.YOU) colors.paneYou else colors.iconInk,
                            )
                        }
                        Column(modifier = Modifier.weight(1f)) {
                            Text(
                                text = tab.displayName,
                                style = KettuType.rowTitle,
                                color = colors.ink,
                                maxLines = 1,
                                overflow = TextOverflow.Ellipsis,
                            )
                            tab.subtitle?.let { sub ->
                                Text(
                                    text = sub,
                                    style = KettuType.facts,
                                    color = colors.ink3,
                                    maxLines = 1,
                                    overflow = TextOverflow.Ellipsis,
                                )
                            }
                        }
                        Box(
                            modifier = Modifier
                                .size(28.dp)
                                .clip(CircleShape)
                                .clickable { onCloseTab(tab) },
                            contentAlignment = Alignment.Center,
                        ) {
                            KettuIconView(icon = KettuIcon.Close, size = 14.dp, tint = colors.ink3)
                        }
                    }
                }
            }
        }
    }
}
