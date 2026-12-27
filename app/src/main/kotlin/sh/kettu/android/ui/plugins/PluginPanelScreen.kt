package cn.sparkon.tutti.ui.plugins

import androidx.activity.compose.BackHandler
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
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.imePadding
import androidx.compose.foundation.layout.navigationBarsPadding
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.itemsIndexed
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.BasicTextField
import androidx.compose.foundation.text.selection.SelectionContainer
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.DropdownMenu
import androidx.compose.material3.DropdownMenuItem
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateListOf
import androidx.compose.runtime.mutableStateMapOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.SolidColor
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import kotlinx.coroutines.launch
import kotlinx.serialization.json.JsonPrimitive
import cn.sparkon.tutti.app.AppModel
import cn.sparkon.tutti.app.HostModel
import cn.sparkon.tutti.app.KettuStrings
import cn.sparkon.tutti.app.SessionRef
import cn.sparkon.tutti.app.runCatchingActive
import cn.sparkon.tutti.theme.KettuIcon
import cn.sparkon.tutti.theme.KettuIconView
import cn.sparkon.tutti.theme.KettuMonoFont
import cn.sparkon.tutti.theme.KettuType
import cn.sparkon.tutti.theme.Palette
import cn.sparkon.tutti.ui.common.AlertDialog
import cn.sparkon.tutti.ui.common.DotMatrix
import cn.sparkon.tutti.ui.common.KettuButton
import cn.sparkon.tutti.ui.common.KettuButtonStyle
import cn.sparkon.tutti.ui.common.KettuCard
import cn.sparkon.tutti.ui.common.KettuGlassStyle
import cn.sparkon.tutti.ui.common.LazyListKeyUtils
import cn.sparkon.tutti.ui.common.KettuMarkdown
import cn.sparkon.tutti.ui.common.KettuSwitch
import cn.sparkon.tutti.ui.common.kettuSwitchRow
import cn.sparkon.tutti.ui.common.KettuTag
import cn.sparkon.tutti.ui.common.kettuGlass
import cn.sparkon.tutti.ui.main.LocalTabletWorkbenchHeaderSlot
import cn.sparkon.tutti.ui.main.RegisterTabletWorkbenchHeader
import cn.sparkon.tutti.ui.main.SecondaryTopBar
import cn.sparkon.tutti.ui.main.TabletWorkbenchHeaderAction
import sh.kettu.kit.client.installedPanelPlugins
import sh.kettu.kit.client.pluginPanelViewAction
import sh.kettu.kit.client.pluginPanelViewDataStrings
import sh.kettu.kit.model.InstalledKettuPlugin
import sh.kettu.kit.model.PluginFormValue
import sh.kettu.kit.model.PluginPanelId
import sh.kettu.kit.model.PluginViewAction
import sh.kettu.kit.model.PluginViewActionResult
import sh.kettu.kit.model.PluginViewBadge
import sh.kettu.kit.model.PluginViewContent
import sh.kettu.kit.model.PluginViewError
import sh.kettu.kit.model.PluginViewErrorCode
import sh.kettu.kit.model.PluginViewOpenTarget
import sh.kettu.kit.model.PluginViewResult
import sh.kettu.kit.model.PluginViewRow
import sh.kettu.kit.model.PluginViewTone
import sh.kettu.kit.model.parsedCode
import sh.kettu.kit.model.parsedTone
import java.util.Locale

// ============================================================================
// Native Declarative Plugin Panel Screen (`ui/plugins/PluginPanelScreen.kt`)
// (1:1 parity with hi-fi `g6-live/plugin*.html` & iOS PR #222 PluginPanelView)
// ============================================================================

private data class PluginViewFrame(
    val panelId: PluginPanelId,
    val params: Map<String, String> = emptyMap(),
    val titleOverride: String? = null,
)

private data class PendingActionConfirmation(
    val action: PluginViewAction,
    val rowId: String?,
    val formValues: Map<String, PluginFormValue>?,
)

/**
 * Native Compose renderer for Kettu plugin declarative views (`list`, `detail`, `form`, `actions`).
 *
 * Loads data via `plugins.viewData` and executes interactions via `plugins.viewAction`, supporting
 * nested view navigation (`open`), confirmation alerts, `Needs setup` onboarding, and panel removal.
 */
@Composable
fun PluginPanelScreen(
    app: AppModel,
    host: HostModel,
    panelId: PluginPanelId,
    onBack: () -> Unit,
    sessionRef: SessionRef? = null,
    projectPath: String? = null,
    onOpenPluginSettings: ((pluginId: String) -> Unit)? = null,
    onRemovedFromWorkbench: (() -> Unit)? = null,
    embedded: Boolean = false,
) {
    val colors = Palette.colors
    val context = LocalContext.current
    val scope = rememberCoroutineScope()
    val locale = remember { Locale.getDefault().toLanguageTag() }

    val viewStack = remember(host.id, panelId) {
        mutableStateListOf(PluginViewFrame(panelId = panelId))
    }
    val currentFrame = viewStack.last()

    var plugin by remember(host.id, panelId.pluginId) { mutableStateOf<InstalledKettuPlugin?>(null) }
    var viewResult by remember(currentFrame) { mutableStateOf<PluginViewResult?>(null) }
    var loading by remember(currentFrame) { mutableStateOf(true) }
    var transportError by remember(currentFrame) { mutableStateOf<String?>(null) }
    var runningActionId by remember { mutableStateOf<String?>(null) }
    var pendingConfirm by remember { mutableStateOf<PendingActionConfirmation?>(null) }
    var moreMenuOpen by remember { mutableStateOf(false) }

    val resolvedSessionId = sessionRef?.sessionId
    val hostUi by host.state.collectAsState()
    val resolvedProjectPath = remember(host, projectPath, sessionRef, hostUi.sessions) {
        projectPath ?: sessionRef?.let { host.sessionSummary(it.sessionId)?.folder }
    }

    suspend fun loadCurrent(silent: Boolean = false) {
        if (!silent) {
            loading = true
            transportError = null
        }
        runCatchingActive {
            if (plugin == null) {
                plugin = host.client.installedPanelPlugins().firstOrNull { it.id == panelId.pluginId }
            }
            viewResult = host.client.pluginPanelViewDataStrings(
                panelId = currentFrame.panelId,
                params = currentFrame.params,
                sessionId = resolvedSessionId,
                projectPath = resolvedProjectPath,
            )
        }.onFailure { err ->
            transportError = err.message ?: KettuStrings.t("Couldn't load plugin panel")
        }
        loading = false
    }

    LaunchedEffect(host.id, currentFrame) {
        loadCurrent(silent = false)
    }

    fun pushOpenTarget(target: PluginViewOpenTarget, fallbackTitle: String? = null) {
        val nextPanelId = PluginPanelId.parse(target.view)
            ?: PluginPanelId(pluginId = currentFrame.panelId.pluginId, viewId = target.view)
        viewStack.add(
            PluginViewFrame(
                panelId = nextPanelId,
                params = target.params,
                titleOverride = fallbackTitle,
            ),
        )
    }

    fun executeAction(
        action: PluginViewAction,
        rowId: String? = null,
        formValues: Map<String, PluginFormValue>? = null,
        confirmed: Boolean = false,
    ) {
        if (action.disabled || runningActionId != null) return
        if (!confirmed && !action.confirm.isNullOrBlank()) {
            pendingConfirm = PendingActionConfirmation(action, rowId, formValues)
            return
        }
        val openDirect = action.open
        if (openDirect != null && formValues == null) {
            pushOpenTarget(openDirect, fallbackTitle = action.label)
            return
        }
        runningActionId = action.id
        scope.launch {
            try {
                val res = host.client.pluginPanelViewAction(
                    panelId = currentFrame.panelId,
                    action = action.id,
                    row = rowId,
                    values = formValues,
                    params = currentFrame.params.takeIf { it.isNotEmpty() }?.mapValues { JsonPrimitive(it.value) },
                    sessionId = resolvedSessionId,
                    projectPath = resolvedProjectPath,
                )
                when (res) {
                    is PluginViewActionResult.Ok -> {
                        res.notice?.takeIf { it.isNotBlank() }?.let { app.showToast(it) }
                        if (res.open != null) {
                            pushOpenTarget(res.open!!)
                        } else {
                            loadCurrent(silent = true)
                        }
                    }
                    is PluginViewActionResult.Failed -> {
                        app.showToast(res.error.detail ?: KettuStrings.t("Action failed"))
                    }
                }
            } catch (e: Throwable) {
                app.showToast(e.message ?: KettuStrings.t("Action failed"))
            } finally {
                runningActionId = null
            }
        }
    }

    fun navigateBack() {
        if (viewStack.size > 1) {
            viewStack.removeAt(viewStack.lastIndex)
        } else {
            onBack()
        }
    }

    BackHandler(enabled = viewStack.size > 1) { navigateBack() }

    val declaredView = plugin?.contents?.views?.firstOrNull { it.id == currentFrame.panelId.viewId }
    val screenTitle = currentFrame.titleOverride
        ?: declaredView?.shownTitle(locale)
        ?: plugin?.contents?.shownTitle(locale)
        ?: currentFrame.panelId.viewId
    val subtitle = plugin?.contents?.shownTitle(locale)?.takeIf { it != screenTitle }
        ?: host.state.value.name
    val headerSlot = LocalTabletWorkbenchHeaderSlot.current

    val moreDropdownMenu: @Composable () -> Unit = {
        DropdownMenu(
            expanded = moreMenuOpen,
            onDismissRequest = { moreMenuOpen = false },
            modifier = Modifier.background(colors.card),
        ) {
            if (onOpenPluginSettings != null) {
                DropdownMenuItem(
                    text = { Text(KettuStrings.t("Plugin settings"), style = KettuType.body, color = colors.ink) },
                    leadingIcon = { KettuIconView(icon = KettuIcon.Settings, size = 16.dp, tint = colors.iconInk) },
                    onClick = {
                        moreMenuOpen = false
                        onOpenPluginSettings(panelId.pluginId)
                    },
                )
            }
            DropdownMenuItem(
                text = { Text(KettuStrings.t("Remove from Workbench"), style = KettuType.body, color = colors.dangerStrong) },
                leadingIcon = { KettuIconView(icon = KettuIcon.Close, size = 16.dp, tint = colors.dangerStrong) },
                onClick = {
                    moreMenuOpen = false
                    OpenedPluginPanels.remove(context, host.id, panelId)
                    onRemovedFromWorkbench?.invoke() ?: onBack()
                },
            )
        }
    }

    RegisterTabletWorkbenchHeader(
        enabled = embedded,
        title = screenTitle,
        subtitle = subtitle,
        onBackOverride = if (viewStack.size > 1) ::navigateBack else null,
        actions = listOf(
            TabletWorkbenchHeaderAction(
                id = "plugin_refresh",
                icon = KettuIcon.Refresh,
                contentDescription = KettuStrings.t("Refresh"),
                onClick = { scope.launch { loadCurrent(silent = false) } },
            ),
            TabletWorkbenchHeaderAction(
                id = "plugin_more",
                icon = KettuIcon.More,
                contentDescription = KettuStrings.t("More"),
                onClick = { moreMenuOpen = true },
                menuContent = moreDropdownMenu,
            ),
        ),
    )

    Column(
        modifier = Modifier
            .fillMaxSize()
            .background(colors.app)
            .navigationBarsPadding()
            .imePadding(),
    ) {
        if (!embedded || (headerSlot == null && viewStack.size > 1)) {
            SecondaryTopBar(
                title = screenTitle,
                subtitle = subtitle,
                onBack = ::navigateBack,
                trailing = {
                    Row(horizontalArrangement = Arrangement.spacedBy(6.dp), verticalAlignment = Alignment.CenterVertically) {
                        Box(
                            modifier = Modifier
                                .size(34.dp)
                                .clip(CircleShape)
                                .background(colors.card)
                                .border(0.5.dp, colors.line, CircleShape)
                                .clickable { scope.launch { loadCurrent(silent = false) } },
                            contentAlignment = Alignment.Center,
                        ) {
                            KettuIconView(icon = KettuIcon.Refresh, size = 16.dp, tint = colors.ink)
                        }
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
                            moreDropdownMenu()
                        }
                    }
                },
            )
        }

        Box(modifier = Modifier.weight(1f).fillMaxWidth()) {
            when {
                loading && viewResult == null -> {
                    Box(modifier = Modifier.fillMaxSize(), contentAlignment = Alignment.Center) {
                        DotMatrix(size = 20.dp, color = colors.fox, animated = true)
                    }
                }
                transportError != null -> {
                    PluginErrorPane(
                        icon = KettuIcon.Alert,
                        title = KettuStrings.t("Couldn't load this panel"),
                        detail = transportError.orEmpty(),
                        actionLabel = KettuStrings.t("Try again"),
                        onAction = { scope.launch { loadCurrent(silent = false) } },
                    )
                }
                viewResult is PluginViewResult.Failed -> {
                    val err = (viewResult as PluginViewResult.Failed).error
                    PluginStructuredErrorPane(
                        plugin = plugin,
                        locale = locale,
                        error = err,
                        onOpenSettings = onOpenPluginSettings?.let { cb -> { cb(panelId.pluginId) } },
                        onRetry = { scope.launch { loadCurrent(silent = false) } },
                    )
                }
                viewResult is PluginViewResult.Ready -> {
                    val content = (viewResult as PluginViewResult.Ready).view
                    when (content) {
                        is PluginViewContent.ListContent -> PluginListViewBody(
                            content = content,
                            runningActionId = runningActionId,
                            onAction = { act, rowId -> executeAction(act, rowId = rowId) },
                        )
                        is PluginViewContent.DetailContent -> PluginDetailViewBody(
                            content = content,
                            runningActionId = runningActionId,
                            onAction = { act -> executeAction(act) },
                        )
                        is PluginViewContent.FormContent -> PluginFormViewBody(
                            content = content,
                            runningActionId = runningActionId,
                            onSubmit = { act, values -> executeAction(act, formValues = values) },
                        )
                        is PluginViewContent.ActionsContent -> PluginActionsViewBody(
                            content = content,
                            runningActionId = runningActionId,
                            onAction = { act -> executeAction(act) },
                        )
                    }
                }
            }
        }
    }

    val confirm = pendingConfirm
    if (confirm != null) {
        AlertDialog(
            onDismissRequest = { pendingConfirm = null },
            containerColor = colors.card,
            title = { Text(confirm.action.label, style = KettuType.navTitle, color = colors.ink) },
            text = { Text(confirm.action.confirm.orEmpty(), style = KettuType.body, color = colors.ink2) },
            confirmButton = {
                TextButton(
                    onClick = {
                        pendingConfirm = null
                        executeAction(
                            action = confirm.action,
                            rowId = confirm.rowId,
                            formValues = confirm.formValues,
                            confirmed = true,
                        )
                    },
                ) {
                    Text(
                        text = confirm.action.label,
                        color = if (confirm.action.destructive) colors.dangerStrong else colors.control,
                    )
                }
            },
            dismissButton = {
                TextButton(onClick = { pendingConfirm = null }) {
                    Text(KettuStrings.t("Cancel"), color = colors.ink2)
                }
            },
        )
    }
}

@Composable
private fun PluginListViewBody(
    content: PluginViewContent.ListContent,
    runningActionId: String?,
    onAction: (PluginViewAction, rowId: String?) -> Unit,
) {
    val colors = Palette.colors
    var query by remember { mutableStateOf("") }
    val filteredRows = remember(content.rows, query) {
        val q = query.trim().lowercase(Locale.ROOT)
        if (q.isEmpty()) content.rows
        else content.rows.filter { r ->
            r.title.lowercase(Locale.ROOT).contains(q) ||
                r.subtitle?.lowercase(Locale.ROOT)?.contains(q) == true ||
                r.badges.any { it.text.lowercase(Locale.ROOT).contains(q) }
        }
    }

    val filteredRowKeys = remember(filteredRows) {
        LazyListKeyUtils.uniqueScopedKeys("row", filteredRows) { it.id }
    }

    LazyColumn(
        modifier = Modifier.fillMaxSize(),
        contentPadding = PaddingValues(16.dp),
        verticalArrangement = Arrangement.spacedBy(10.dp),
    ) {
        if (content.scope.isNotEmpty() || content.actions.isNotEmpty()) {
            item(key = "scope_and_actions") {
                Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
                    if (content.scope.isNotEmpty()) {
                        Text(
                            text = content.scope.joinToString(" · "),
                            style = KettuType.tag,
                            color = colors.ink3,
                        )
                    }
                    if (content.actions.isNotEmpty()) {
                        Row(
                            modifier = Modifier.fillMaxWidth().horizontalScroll(rememberScrollState()),
                            horizontalArrangement = Arrangement.spacedBy(8.dp),
                        ) {
                            content.actions.forEach { act ->
                                KettuButton(
                                    text = act.label,
                                    icon = act.icon?.let(::pluginViewIcon),
                                    style = when {
                                        act.destructive -> KettuButtonStyle.Danger
                                        act.primary -> KettuButtonStyle.Primary
                                        else -> KettuButtonStyle.Subtle
                                    },
                                    compact = true,
                                    enabled = !act.disabled && runningActionId == null,
                                    onClick = { onAction(act, null) },
                                )
                            }
                        }
                    }
                }
            }
        }

        if (content.rows.size > 8) {
            item(key = "filter_box") {
                Row(
                    modifier = Modifier
                        .fillMaxWidth()
                        .clip(RoundedCornerShape(12.dp))
                        .background(colors.subtle)
                        .border(0.5.dp, colors.line, RoundedCornerShape(12.dp))
                        .padding(horizontal = 12.dp, vertical = 9.dp),
                    verticalAlignment = Alignment.CenterVertically,
                    horizontalArrangement = Arrangement.spacedBy(8.dp),
                ) {
                    KettuIconView(icon = KettuIcon.Search, size = 15.dp, tint = colors.ink3)
                    Box(modifier = Modifier.weight(1f)) {
                        if (query.isEmpty()) {
                            Text(KettuStrings.t("Filter…"), style = KettuType.body, color = colors.faint)
                        }
                        BasicTextField(
                            value = query,
                            onValueChange = { query = it },
                            singleLine = true,
                            textStyle = KettuType.body.copy(color = colors.ink),
                            cursorBrush = SolidColor(colors.control),
                            modifier = Modifier.fillMaxWidth(),
                        )
                    }
                }
            }
        }

        if (filteredRows.isEmpty()) {
            item(key = "empty_list") {
                KettuCard(modifier = Modifier.fillMaxWidth(), padding = PaddingValues(18.dp)) {
                    Column(
                        modifier = Modifier.fillMaxWidth(),
                        horizontalAlignment = Alignment.CenterHorizontally,
                        verticalArrangement = Arrangement.spacedBy(6.dp),
                    ) {
                        Text(
                            text = content.empty?.title ?: KettuStrings.t("Nothing here yet"),
                            style = KettuType.rowTitle,
                            color = colors.ink,
                        )
                        content.empty?.description?.let { desc ->
                            Text(text = desc, style = KettuType.facts, color = colors.ink3, textAlign = TextAlign.Center)
                        }
                    }
                }
            }
        } else {
            itemsIndexed(filteredRows, key = { idx, _ -> filteredRowKeys[idx] }) { _, row ->
                PluginListRowCard(
                    row = row,
                    runningActionId = runningActionId,
                    onAction = { act -> onAction(act, row.id) },
                )
            }
        }

        if (content.truncated) {
            item(key = "truncated") {
                Text(
                    text = KettuStrings.t("Showing the latest items only."),
                    style = KettuType.tag,
                    color = colors.ink3,
                )
            }
        }
    }
}

@Composable
private fun PluginListRowCard(
    row: PluginViewRow,
    runningActionId: String?,
    onAction: (PluginViewAction) -> Unit,
) {
    val colors = Palette.colors
    val primaryOpenAction = row.actions.firstOrNull { it.open != null } ?: row.actions.firstOrNull()
    KettuCard(
        modifier = Modifier
            .fillMaxWidth()
            .then(
                if (primaryOpenAction != null && !primaryOpenAction.disabled) {
                    Modifier.clickable { onAction(primaryOpenAction) }
                } else {
                    Modifier
                },
            ),
        padding = PaddingValues(13.dp),
    ) {
        Row(
            modifier = Modifier.fillMaxWidth(),
            verticalAlignment = Alignment.Top,
            horizontalArrangement = Arrangement.spacedBy(10.dp),
        ) {
            row.icon?.let { iconName ->
                KettuIconView(
                    icon = pluginViewIcon(iconName),
                    size = 18.dp,
                    tint = colors.iconInk,
                    modifier = Modifier.padding(top = 2.dp),
                )
            }
            Column(modifier = Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(4.dp)) {
                Row(
                    verticalAlignment = Alignment.CenterVertically,
                    horizontalArrangement = Arrangement.spacedBy(6.dp),
                ) {
                    Text(
                        text = row.title,
                        style = if (row.mono) KettuType.code.copy(fontWeight = FontWeight.Medium) else KettuType.rowTitle,
                        color = colors.ink,
                        maxLines = 2,
                        overflow = TextOverflow.Ellipsis,
                        modifier = Modifier.weight(1f),
                    )
                    row.end?.takeIf { it.isNotBlank() }?.let { end ->
                        Text(text = end, style = KettuType.tag, color = colors.ink3)
                    }
                }
                row.subtitle?.takeIf { it.isNotBlank() }?.let { sub ->
                    Text(
                        text = sub,
                        style = KettuType.facts,
                        color = colors.ink3,
                        maxLines = 2,
                        overflow = TextOverflow.Ellipsis,
                    )
                }
                if (row.badges.isNotEmpty()) {
                    Row(
                        modifier = Modifier.horizontalScroll(rememberScrollState()),
                        horizontalArrangement = Arrangement.spacedBy(6.dp),
                    ) {
                        row.badges.forEach { badge -> PluginBadgePill(badge) }
                    }
                }
                if (row.actions.size > 1 || (row.actions.size == 1 && row.actions[0].open == null)) {
                    Row(
                        modifier = Modifier.padding(top = 4.dp).horizontalScroll(rememberScrollState()),
                        horizontalArrangement = Arrangement.spacedBy(6.dp),
                    ) {
                        row.actions.forEach { act ->
                            KettuButton(
                                text = act.label,
                                icon = act.icon?.let(::pluginViewIcon),
                                style = when {
                                    act.destructive -> KettuButtonStyle.Danger
                                    act.primary -> KettuButtonStyle.Primary
                                    else -> KettuButtonStyle.Subtle
                                },
                                compact = true,
                                enabled = !act.disabled && runningActionId == null,
                                onClick = { onAction(act) },
                            )
                        }
                    }
                }
            }
            if (primaryOpenAction?.open != null) {
                KettuIconView(icon = KettuIcon.ChevronRight, size = 16.dp, tint = colors.faint)
            }
        }
    }
}

@Composable
private fun PluginDetailViewBody(
    content: PluginViewContent.DetailContent,
    runningActionId: String?,
    onAction: (PluginViewAction) -> Unit,
) {
    val colors = Palette.colors
    Box(modifier = Modifier.fillMaxSize()) {
        Column(
            modifier = Modifier
                .fillMaxSize()
                .verticalScroll(rememberScrollState())
                .padding(
                    start = 16.dp,
                    end = 16.dp,
                    top = 14.dp,
                    bottom = if (content.actions.isNotEmpty()) 90.dp else 24.dp,
                ),
            verticalArrangement = Arrangement.spacedBy(12.dp),
        ) {
            if (!content.title.isNullOrBlank() || !content.subtitle.isNullOrBlank() || content.badges.isNotEmpty()) {
                Column(verticalArrangement = Arrangement.spacedBy(6.dp)) {
                    content.title?.takeIf { it.isNotBlank() }?.let { t ->
                        Text(text = t, style = KettuType.hello, color = colors.ink)
                    }
                    content.subtitle?.takeIf { it.isNotBlank() }?.let { s ->
                        Text(text = s, style = KettuType.facts, color = colors.ink3)
                    }
                    if (content.badges.isNotEmpty()) {
                        Row(
                            modifier = Modifier.horizontalScroll(rememberScrollState()),
                            horizontalArrangement = Arrangement.spacedBy(6.dp),
                        ) {
                            content.badges.forEach { PluginBadgePill(it) }
                        }
                    }
                }
            }

            if (content.fields.isNotEmpty()) {
                KettuCard(modifier = Modifier.fillMaxWidth(), padding = PaddingValues(0.dp)) {
                    content.fields.forEachIndexed { idx, field ->
                        if (idx > 0) {
                            HorizontalDivider(thickness = 0.5.dp, color = colors.lineSubtle, modifier = Modifier.padding(start = 14.dp))
                        }
                        Row(
                            modifier = Modifier
                                .fillMaxWidth()
                                .padding(horizontal = 14.dp, vertical = 10.dp),
                            verticalAlignment = Alignment.CenterVertically,
                            horizontalArrangement = Arrangement.spacedBy(12.dp),
                        ) {
                            Text(text = field.label, style = KettuType.facts, color = colors.ink3)
                            Spacer(Modifier.weight(1f))
                            SelectionContainer {
                                Text(
                                    text = field.value,
                                    style = if (field.mono == true) KettuType.code else KettuType.rowTitle,
                                    color = colors.ink,
                                    maxLines = 2,
                                    overflow = TextOverflow.Ellipsis,
                                )
                            }
                        }
                    }
                }
            }

            content.body?.takeIf { it.isNotBlank() }?.let { body ->
                KettuCard(modifier = Modifier.fillMaxWidth(), padding = PaddingValues(14.dp)) {
                    KettuMarkdown(markdown = body, onLinkClick = {})
                }
            }
        }

        // Bottom floating glass action bar
        if (content.actions.isNotEmpty()) {
            Row(
                modifier = Modifier
                    .align(Alignment.BottomCenter)
                    .fillMaxWidth()
                    .padding(horizontal = 14.dp, vertical = 10.dp)
                    .kettuGlass(shape = RoundedCornerShape(18.dp), style = KettuGlassStyle.Tray)
                    .padding(10.dp),
                horizontalArrangement = Arrangement.spacedBy(8.dp),
            ) {
                content.actions.forEach { act ->
                    KettuButton(
                        text = act.label,
                        icon = act.icon?.let(::pluginViewIcon),
                        style = when {
                            act.destructive -> KettuButtonStyle.Danger
                            act.primary -> KettuButtonStyle.Primary
                            else -> KettuButtonStyle.Subtle
                        },
                        enabled = !act.disabled && runningActionId == null,
                        onClick = { onAction(act) },
                        modifier = Modifier.weight(1f),
                    )
                }
            }
        }
    }
}

@Composable
private fun PluginFormViewBody(
    content: PluginViewContent.FormContent,
    runningActionId: String?,
    onSubmit: (PluginViewAction, Map<String, PluginFormValue>) -> Unit,
) {
    val colors = Palette.colors
    val values = remember(content) {
        mutableStateMapOf<String, PluginFormValue>().apply {
            content.fields.forEach { field ->
                put(field.key, PluginFormValue.fromField(field))
            }
        }
    }

    val missingRequired = content.fields.any { field ->
        if (!field.required) false
        else {
            val v = values[field.key]
            v is PluginFormValue.TextVal && v.value.trim().isEmpty()
        }
    }

    Column(
        modifier = Modifier
            .fillMaxSize()
            .verticalScroll(rememberScrollState())
            .padding(16.dp),
        verticalArrangement = Arrangement.spacedBy(12.dp),
    ) {
        content.fields.forEach { field ->
            val current = values[field.key] ?: PluginFormValue.fromField(field)
            when (field.type) {
                "switch" -> {
                    val checked = (current as? PluginFormValue.BoolVal)?.value ?: false
                    val onToggleField: (Boolean) -> Unit = { values[field.key] = PluginFormValue.BoolVal(it) }
                    KettuCard(modifier = Modifier.fillMaxWidth(), padding = PaddingValues(horizontal = 14.dp, vertical = 11.dp)) {
                        Row(
                            modifier = Modifier
                                .fillMaxWidth()
                                .kettuSwitchRow(
                                    checked = checked,
                                    onCheckedChange = onToggleField,
                                ),
                            verticalAlignment = Alignment.CenterVertically,
                            horizontalArrangement = Arrangement.spacedBy(12.dp),
                        ) {
                            Column(modifier = Modifier.weight(1f)) {
                                Text(text = field.label, style = KettuType.rowTitle, color = colors.ink)
                                field.description?.let { Text(text = it, style = KettuType.facts, color = colors.ink3) }
                            }
                            KettuSwitch(
                                checked = checked,
                                onCheckedChange = onToggleField,
                                decorative = true,
                            )
                        }
                    }
                }
                "choice" -> {
                    val chosen = (current as? PluginFormValue.TextVal)?.value.orEmpty()
                    Column(verticalArrangement = Arrangement.spacedBy(6.dp)) {
                        Text(text = field.label, style = KettuType.section, color = colors.ink3)
                        field.description?.let { Text(text = it, style = KettuType.facts, color = colors.ink3) }
                        Row(
                            modifier = Modifier.fillMaxWidth().horizontalScroll(rememberScrollState()),
                            horizontalArrangement = Arrangement.spacedBy(6.dp),
                        ) {
                            field.options.forEach { opt ->
                                val selected = opt.value == chosen
                                Box(
                                    modifier = Modifier
                                        .clip(CircleShape)
                                        .background(if (selected) colors.primaryBg else colors.subtle)
                                        .clickable { values[field.key] = PluginFormValue.TextVal(opt.value) }
                                        .padding(horizontal = 12.dp, vertical = 7.dp),
                                ) {
                                    Text(
                                        text = opt.label,
                                        style = KettuType.tag.copy(fontWeight = if (selected) FontWeight.SemiBold else FontWeight.Normal),
                                        color = if (selected) colors.primaryInk else colors.ink2,
                                    )
                                }
                            }
                        }
                    }
                }
                else -> {
                    val textVal = (current as? PluginFormValue.TextVal)?.value.orEmpty()
                    OutlinedTextField(
                        value = textVal,
                        onValueChange = { next ->
                            val capped = field.maxLength?.let { next.take(it) } ?: next
                            values[field.key] = PluginFormValue.TextVal(capped)
                        },
                        label = { Text(field.label) },
                        placeholder = field.placeholder?.let { ph -> { Text(ph) } },
                        supportingText = field.description?.let { d -> { Text(d) } },
                        modifier = Modifier.fillMaxWidth(),
                    )
                }
            }
        }

        val submit = content.submit ?: content.actions.firstOrNull()
        if (submit != null) {
            Spacer(Modifier.height(4.dp))
            KettuButton(
                text = submit.label,
                icon = submit.icon?.let(::pluginViewIcon),
                style = if (submit.destructive) KettuButtonStyle.Danger else KettuButtonStyle.Primary,
                enabled = !submit.disabled && !missingRequired && runningActionId == null,
                onClick = { onSubmit(submit, values.toMap()) },
                modifier = Modifier.fillMaxWidth(),
            )
        }
    }
}

@Composable
private fun PluginActionsViewBody(
    content: PluginViewContent.ActionsContent,
    runningActionId: String?,
    onAction: (PluginViewAction) -> Unit,
) {
    val colors = Palette.colors
    Column(
        modifier = Modifier
            .fillMaxSize()
            .verticalScroll(rememberScrollState())
            .padding(16.dp),
        verticalArrangement = Arrangement.spacedBy(10.dp),
    ) {
        content.text?.takeIf { it.isNotBlank() }?.let { txt ->
            Text(text = txt, style = KettuType.body, color = colors.ink2)
        }
        content.actions.forEach { act ->
            KettuCard(
                modifier = Modifier
                    .fillMaxWidth()
                    .clickable(enabled = !act.disabled && runningActionId == null) { onAction(act) },
                padding = PaddingValues(14.dp),
            ) {
                Row(
                    verticalAlignment = Alignment.CenterVertically,
                    horizontalArrangement = Arrangement.spacedBy(12.dp),
                ) {
                    KettuIconView(
                        icon = pluginViewIcon(act.icon),
                        size = 20.dp,
                        tint = when {
                            act.destructive -> colors.dangerStrong
                            act.primary -> colors.control
                            else -> colors.iconInk
                        },
                    )
                    Column(modifier = Modifier.weight(1f)) {
                        Text(
                            text = act.label,
                            style = KettuType.rowTitle.copy(fontWeight = FontWeight.Medium),
                            color = if (act.destructive) colors.dangerStrong else colors.ink,
                        )
                        act.description?.takeIf { it.isNotBlank() }?.let { desc ->
                            Text(text = desc, style = KettuType.facts, color = colors.ink3)
                        }
                    }
                    if (runningActionId == act.id) {
                        DotMatrix(size = 14.dp, color = colors.fox, animated = true)
                    } else {
                        KettuIconView(icon = KettuIcon.ChevronRight, size = 16.dp, tint = colors.faint)
                    }
                }
            }
        }
    }
}

@Composable
private fun PluginBadgePill(badge: PluginViewBadge) {
    val colors = Palette.colors
    val (fg, bg) = when (badge.parsedTone) {
        PluginViewTone.OK -> colors.ok to colors.ok.copy(alpha = 0.14f)
        PluginViewTone.WARN -> colors.warning to colors.warningTint
        PluginViewTone.DANGER -> colors.dangerStrong to colors.dangerTint
        PluginViewTone.INFO, PluginViewTone.ACCENT -> colors.primaryInk to colors.primaryBg
        PluginViewTone.NEUTRAL -> colors.ink2 to colors.subtle
    }
    KettuTag(text = badge.text, color = fg, background = bg)
}

@Composable
private fun PluginStructuredErrorPane(
    plugin: InstalledKettuPlugin?,
    locale: String,
    error: PluginViewError,
    onOpenSettings: (() -> Unit)?,
    onRetry: () -> Unit,
) {
    val colors = Palette.colors
    if (error.parsedCode == PluginViewErrorCode.NEEDS_SETUP) {
        Box(modifier = Modifier.fillMaxSize().padding(24.dp), contentAlignment = Alignment.Center) {
            Column(
                horizontalAlignment = Alignment.CenterHorizontally,
                verticalArrangement = Arrangement.spacedBy(10.dp),
            ) {
                if (plugin != null) {
                    PluginPanelMark(plugin = plugin, locale = locale, size = 52.dp, cornerRadius = 14.dp)
                } else {
                    KettuIconView(icon = KettuIcon.Settings, size = 34.dp, tint = colors.warning)
                }
                Text(text = KettuStrings.t("Needs setup"), style = KettuType.navTitle, color = colors.ink)
                Text(
                    text = error.detail ?: KettuStrings.t("Configure this plugin's credentials or settings before opening its panel."),
                    style = KettuType.facts,
                    color = colors.ink3,
                    textAlign = TextAlign.Center,
                )
                if (onOpenSettings != null) {
                    KettuButton(
                        text = KettuStrings.t("Open plugin settings"),
                        icon = KettuIcon.Settings,
                        style = KettuButtonStyle.Primary,
                        onClick = onOpenSettings,
                    )
                } else {
                    KettuButton(text = KettuStrings.t("Try again"), compact = true, onClick = onRetry)
                }
            }
        }
    } else {
        val title = when (error.parsedCode) {
            PluginViewErrorCode.OFFLINE -> KettuStrings.t("Service offline")
            PluginViewErrorCode.DENIED -> KettuStrings.t("Access denied")
            PluginViewErrorCode.NOT_FOUND -> KettuStrings.t("Not found")
            else -> KettuStrings.t("Couldn't load this panel")
        }
        PluginErrorPane(
            icon = KettuIcon.AlertCircle,
            title = title,
            detail = error.detail ?: error.code,
            actionLabel = KettuStrings.t("Try again"),
            onAction = onRetry,
        )
    }
}

@Composable
private fun PluginErrorPane(
    icon: KettuIcon,
    title: String,
    detail: String,
    actionLabel: String,
    onAction: () -> Unit,
) {
    val colors = Palette.colors
    Box(modifier = Modifier.fillMaxSize().padding(24.dp), contentAlignment = Alignment.Center) {
        Column(
            horizontalAlignment = Alignment.CenterHorizontally,
            verticalArrangement = Arrangement.spacedBy(8.dp),
        ) {
            KettuIconView(icon = icon, size = 32.dp, tint = colors.faint)
            Text(text = title, style = KettuType.navTitle, color = colors.ink)
            Text(text = detail, style = KettuType.facts, color = colors.ink3, textAlign = TextAlign.Center)
            Spacer(Modifier.height(4.dp))
            KettuButton(text = actionLabel, compact = true, onClick = onAction)
        }
    }
}
