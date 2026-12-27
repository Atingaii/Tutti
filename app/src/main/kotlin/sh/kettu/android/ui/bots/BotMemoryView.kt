package cn.sparkon.tutti.ui.bots

import androidx.compose.foundation.BorderStroke
import androidx.compose.foundation.ExperimentalFoundationApi
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.combinedClickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.BasicTextField
import androidx.compose.material3.DropdownMenuItem
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableLongStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.SolidColor
import androidx.compose.ui.hapticfeedback.HapticFeedbackType
import androidx.compose.ui.platform.LocalClipboardManager
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalHapticFeedback
import androidx.compose.ui.text.AnnotatedString
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch
import kotlinx.serialization.json.JsonObject
import cn.sparkon.tutti.app.AppModel
import cn.sparkon.tutti.app.AppRoute
import cn.sparkon.tutti.app.HostManagePage
import cn.sparkon.tutti.app.HostModel
import cn.sparkon.tutti.app.KettuStrings
import cn.sparkon.tutti.app.runCatchingActive
import cn.sparkon.tutti.theme.KettuIcon
import cn.sparkon.tutti.theme.KettuIconView
import cn.sparkon.tutti.theme.KettuType
import cn.sparkon.tutti.theme.Palette
import cn.sparkon.tutti.ui.common.AlertDialog
import cn.sparkon.tutti.ui.common.DotMatrix
import cn.sparkon.tutti.ui.common.DropdownMenu
import cn.sparkon.tutti.ui.common.HostLinkVisual
import cn.sparkon.tutti.ui.common.KettuButton
import cn.sparkon.tutti.ui.common.KettuButtonStyle
import cn.sparkon.tutti.ui.common.LazyListKeyUtils
import cn.sparkon.tutti.ui.common.KettuTag
import cn.sparkon.tutti.ui.common.SwipeRevealRow
import cn.sparkon.tutti.ui.common.SwipeRowAction
import cn.sparkon.tutti.ui.common.swipeRevealSemantics
import cn.sparkon.tutti.ui.hosts.MemoryDegradedLayerCard
import cn.sparkon.tutti.ui.hosts.MemoryEditorSheet
import cn.sparkon.tutti.ui.hosts.MemorySourcePill
import cn.sparkon.tutti.ui.hosts.SemanticSearchBadge
import cn.sparkon.tutti.ui.hosts.memoryBuiltinDisplayName
import cn.sparkon.tutti.ui.hosts.openExternalMemoryUrl
import sh.kettu.kit.client.memoryEntries
import sh.kettu.kit.client.memoryOverview
import sh.kettu.kit.client.queryMemory
import sh.kettu.kit.client.removeMemory
import sh.kettu.kit.model.BotMemoryProposal
import sh.kettu.kit.model.BotView
import sh.kettu.kit.model.HostAdminEvent
import sh.kettu.kit.model.MemoryEntry
import sh.kettu.kit.model.MemoryLayer
import sh.kettu.kit.model.MemoryLayerBackendStatus
import sh.kettu.kit.model.MemoryOverview
import sh.kettu.kit.model.MemoryScope
import sh.kettu.kit.model.isValidExternalMemoryUrl
import sh.kettu.kit.model.memoryBackendDisplayName
import sh.kettu.kit.model.parsePluginMemoryBackendId

private const val BOT_MEMORY_PAGE_SIZE = 30

/**
 * Dedicated Bot shared memory view:
 * - Optional lightweight clickable source pill when the Bot layer uses an external memory plugin
 * - Pending external `BotMemoryProposal` approval cards (`Waiting for you` with Remember / Skip)
 * - Non-silent degraded guide card when an external Bot provider needs setup, is disabled, errors, or is missing
 * - Raised search bar with debounced `memory.query`, semantic badge, and `Load more` pagination
 * - Capability- and `readOnly`-aware swipe/context actions, external URL launch, and `memory.get` detail sheet
 * - Precedence footer (`Project › <Bot> › Global`) and link to Settings › Memory
 */
@OptIn(ExperimentalFoundationApi::class)
@Composable
fun BotMemoryView(
    app: AppModel,
    host: HostModel,
    bot: BotView,
    addTrigger: Int,
    onNavigate: (AppRoute) -> Unit,
    onCanWriteChanged: ((Boolean) -> Unit)? = null,
) {
    val colors = Palette.colors
    val scope = rememberCoroutineScope()
    val context = LocalContext.current
    val clipboard = LocalClipboardManager.current
    val haptic = LocalHapticFeedback.current

    val hostState by host.state.collectAsState()
    val isOnline = hostState.effectiveLinkVisual() == HostLinkVisual.Online
    val proposals = hostState.botMemoryProposals[bot.id].orEmpty()
    val memoryScope = remember(bot.id) { MemoryScope.Bot(bot.id) }

    var overview by remember(host.id, bot.id) { mutableStateOf<MemoryOverview?>(null) }
    var entries by remember(host.id, bot.id) { mutableStateOf<List<MemoryEntry>>(emptyList()) }
    var hasMore by remember(host.id, bot.id) { mutableStateOf(false) }
    var totalCount by remember(host.id, bot.id) { mutableStateOf<Int?>(null) }
    var queryMode by remember(host.id, bot.id) { mutableStateOf<String?>(null) }
    var loadingMore by remember(host.id, bot.id) { mutableStateOf(false) }
    var loading by remember(host.id, bot.id) { mutableStateOf(true) }
    var loadError by remember(host.id, bot.id) { mutableStateOf<String?>(null) }
    var searchQuery by rememberSaveable(host.id, bot.id) { mutableStateOf("") }
    var openedSwipeKey by remember { mutableStateOf<String?>(null) }
    var refreshNonce by remember(host.id, bot.id) { mutableLongStateOf(0L) }
    var lastExternalQueryKey by remember(host.id, bot.id) { mutableStateOf<String?>(null) }

    var editorOpen by remember { mutableStateOf(false) }
    var editingEntry by remember { mutableStateOf<MemoryEntry?>(null) }
    var editorInitialEdit by remember { mutableStateOf(false) }
    var deletingEntry by remember { mutableStateOf<MemoryEntry?>(null) }
    var answeringProposalId by remember { mutableStateOf<String?>(null) }

    val botStatus = overview?.layerStatus(MemoryLayer.BOT) ?: MemoryLayerBackendStatus.BUILTIN
    val globalStatus = overview?.layerStatus(MemoryLayer.GLOBAL) ?: MemoryLayerBackendStatus.BUILTIN
    val canWrite = isOnline && botStatus.canWrite
    val providerName = if (botStatus.isBuiltin) {
        null
    } else {
        memoryBackendDisplayName(botStatus.backendId, overview?.availableBackends, memoryBuiltinDisplayName())
    }

    fun openBotMemorySource() {
        val parsed = parsePluginMemoryBackendId(botStatus.backendId)
        if (botStatus.state != "missing" && parsed != null) {
            onNavigate(AppRoute.PluginHome(host.id, parsed.pluginId))
        } else {
            onNavigate(AppRoute.HostManage(host.id, HostManagePage.Memory))
        }
    }

    LaunchedEffect(canWrite) {
        onCanWriteChanged?.invoke(canWrite)
    }

    suspend fun fetchEntries(ov: MemoryOverview?, queryText: String) {
        val status = ov?.layerStatus(MemoryLayer.BOT) ?: MemoryLayerBackendStatus.BUILTIN
        if (status.isDegraded) {
            entries = emptyList()
            hasMore = false
            totalCount = null
            queryMode = null
            return
        }
        if (!status.isBuiltin) {
            val trimmed = queryText.trim()
            val queryKey = "${bot.id}:$trimmed:${status.backendId}:${status.state}"
            val result = host.client.queryMemory(
                scope = memoryScope,
                query = trimmed.ifEmpty { null },
                offset = 0,
                limit = BOT_MEMORY_PAGE_SIZE,
            )
            entries = result.items
            hasMore = result.hasMore
            totalCount = result.total
            queryMode = result.mode
            lastExternalQueryKey = queryKey
        } else {
            val list = host.client.memoryEntries(memoryScope)
            entries = list
            hasMore = false
            totalCount = list.size
            queryMode = null
        }
    }

    fun reload() {
        if (!isOnline) {
            loading = false
            return
        }
        scope.launch {
            loading = true
            loadError = null
            host.refreshBotMemoryProposals(bot.id)
            val fetchedOverview = runCatching { host.client.memoryOverview() }.getOrNull()
            if (fetchedOverview != null) overview = fetchedOverview
            runCatching { fetchEntries(fetchedOverview ?: overview, searchQuery) }
                .onFailure { loadError = it.message ?: KettuStrings.t("Failed to load memory") }
            loading = false
        }
    }

    fun loadMore() {
        if (!isOnline || botStatus.isBuiltin || botStatus.isDegraded || !hasMore || loadingMore) return
        scope.launch {
            loadingMore = true
            loadError = null
            runCatching {
                val trimmed = searchQuery.trim()
                val page = host.client.queryMemory(
                    scope = memoryScope,
                    query = trimmed.ifEmpty { null },
                    offset = entries.size,
                    limit = BOT_MEMORY_PAGE_SIZE,
                )
                val seen = entries.mapTo(HashSet(entries.size)) { it.id }
                val appended = page.items.filter { seen.add(it.id) }
                entries = entries + appended
                hasMore = page.hasMore && appended.isNotEmpty()
                if (page.total != null) totalCount = page.total
                if (page.mode != null) queryMode = page.mode
            }.onFailure { loadError = it.message ?: KettuStrings.t("Failed to load memory") }
            loadingMore = false
        }
    }

    LaunchedEffect(host.id, bot.id, isOnline, refreshNonce) {
        reload()
    }

    // Debounced remote search when Bot layer uses an external memory plugin
    LaunchedEffect(host.id, bot.id, isOnline, searchQuery, botStatus.backendId, botStatus.state) {
        if (!isOnline || botStatus.isBuiltin || botStatus.isDegraded) return@LaunchedEffect
        val key = "${bot.id}:${searchQuery.trim()}:${botStatus.backendId}:${botStatus.state}"
        if (key == lastExternalQueryKey) return@LaunchedEffect
        if (searchQuery.isNotEmpty()) delay(280)
        loading = true
        loadError = null
        try {
            runCatchingActive { fetchEntries(overview, searchQuery) }
                .onFailure { loadError = it.message ?: KettuStrings.t("Failed to load memory") }
        } finally {
            // Going back to the query already shown starts no new load that would clear this.
            loading = false
        }
    }

    // Stay in sync when provider settings or plugins change on the host
    LaunchedEffect(host.id) {
        host.channel.events.collect { raw ->
            val obj = raw.payload as? JsonObject ?: return@collect
            when (HostAdminEvent.fromJson(obj)) {
                HostAdminEvent.MemoryChanged,
                HostAdminEvent.PluginsChanged,
                -> refreshNonce++
                else -> Unit
            }
        }
    }

    LaunchedEffect(addTrigger) {
        if (addTrigger > 0 && canWrite) {
            editingEntry = null
            editorInitialEdit = true
            editorOpen = true
        }
    }

    val trimmed = searchQuery.trim()
    val filteredEntries = remember(entries, trimmed, botStatus.isBuiltin) {
        if (!botStatus.isBuiltin || trimmed.isEmpty()) entries
        else entries.filter {
            it.title.contains(trimmed, ignoreCase = true) ||
                it.description.contains(trimmed, ignoreCase = true) ||
                it.body.contains(trimmed, ignoreCase = true)
        }
    }
    val showSemanticBadge = botStatus.supportsSemanticSearch || queryMode == "semantic"

    LazyColumn(
        modifier = Modifier.fillMaxSize(),
        contentPadding = PaddingValues(horizontal = 16.dp, vertical = 12.dp),
        verticalArrangement = Arrangement.spacedBy(12.dp),
    ) {
        // Lightweight external memory provider source indicator (no duplicate provider dropdown here)
        if (!botStatus.isBuiltin) {
            item(key = "bot_memory_source_pill") {
                Row(
                    modifier = Modifier
                        .fillMaxWidth()
                        .padding(horizontal = 2.dp),
                    verticalAlignment = Alignment.CenterVertically,
                    horizontalArrangement = Arrangement.SpaceBetween,
                ) {
                    Text(
                        text = KettuStrings.t("Memory provider"),
                        style = KettuType.tag,
                        color = colors.ink3,
                    )
                    MemorySourcePill(
                        status = botStatus,
                        backends = overview?.availableBackends,
                        onClick = ::openBotMemorySource,
                    )
                }
            }
        }

        // Pending external Bot memory proposals
        if (proposals.isNotEmpty()) {
            item(key = "proposals_hdr") {
                Text(
                    text = KettuStrings.t("Waiting for you (board)"),
                    style = KettuType.section.copy(fontSize = 13.sp, fontWeight = FontWeight.SemiBold),
                    color = colors.att,
                    modifier = Modifier.padding(horizontal = 4.dp),
                )
            }
            items(LazyListKeyUtils.deduplicateByKey(proposals) { it.id }, key = { "prop_${it.id}" }) { prop ->
                BotMemoryProposalCard(
                    proposal = prop,
                    busy = answeringProposalId == prop.id,
                    canRemember = canWrite && answeringProposalId == null,
                    canSkip = isOnline && answeringProposalId == null,
                    onAnswer = { rememberIt ->
                        answeringProposalId = prop.id
                        scope.launch {
                            host.answerBotMemoryProposal(
                                botId = bot.id,
                                sessionId = prop.sessionId,
                                entryId = prop.entryId,
                                remember = rememberIt,
                            ).onSuccess {
                                haptic.performHapticFeedback(HapticFeedbackType.Confirm)
                                reload()
                            }.onFailure {
                                app.showToast(it.message ?: KettuStrings.t("Action failed"))
                            }
                            answeringProposalId = null
                        }
                    },
                )
            }
        }

        // Non-silent degraded guide card when external Bot provider is unavailable
        if (botStatus.isDegraded) {
            overview?.let { ov ->
                item(key = "bot_memory_degraded") {
                    MemoryDegradedLayerCard(
                        app = app,
                        host = host,
                        layer = MemoryLayer.BOT,
                        status = botStatus,
                        providers = ov.effectiveProviders,
                        backends = ov.availableBackends,
                        onNavigate = onNavigate,
                        onSwitchedToBuiltin = ::reload,
                    )
                }
            }
        } else {
            // Raised search bar
            if (entries.isNotEmpty() || searchQuery.isNotEmpty() || !botStatus.isBuiltin) {
                item(key = "memory_search") {
                    val shape = RoundedCornerShape(12.dp)
                    Row(
                        modifier = Modifier
                            .fillMaxWidth()
                            .height(40.dp)
                            .clip(shape)
                            .background(colors.card)
                            .border(0.5.dp, colors.line, shape)
                            .padding(horizontal = 12.dp),
                        verticalAlignment = Alignment.CenterVertically,
                        horizontalArrangement = Arrangement.spacedBy(8.dp),
                    ) {
                        KettuIconView(icon = KettuIcon.Search, size = 15.dp, tint = colors.faint)
                        Box(modifier = Modifier.weight(1f)) {
                            if (searchQuery.isEmpty()) {
                                Text(
                                    text = if (botStatus.supportsSemanticSearch) {
                                        KettuStrings.t("Semantic search memory")
                                    } else {
                                        KettuStrings.t("Search memory")
                                    },
                                    style = KettuType.facts.copy(fontSize = 14.5.sp),
                                    color = colors.faint,
                                    maxLines = 1,
                                    overflow = TextOverflow.Ellipsis,
                                )
                            }
                            BasicTextField(
                                value = searchQuery,
                                onValueChange = { searchQuery = it },
                                singleLine = true,
                                textStyle = KettuType.facts.copy(fontSize = 14.5.sp, color = colors.ink),
                                cursorBrush = SolidColor(colors.control),
                                modifier = Modifier.fillMaxWidth(),
                            )
                        }
                        if (showSemanticBadge) {
                            SemanticSearchBadge()
                        }
                        if (searchQuery.isNotEmpty()) {
                            KettuIconView(
                                icon = KettuIcon.XCircle,
                                size = 15.dp,
                                tint = colors.faint,
                                modifier = Modifier.clickable { searchQuery = "" },
                            )
                        }
                    }
                }
            }

            if (!loadError.isNullOrBlank()) {
                item(key = "memory_error") {
                    Surface(
                        shape = RoundedCornerShape(12.dp),
                        color = colors.dangerTint,
                        border = BorderStroke(0.5.dp, colors.dangerBorder),
                    ) {
                        Text(
                            text = loadError!!,
                            style = KettuType.facts,
                            color = colors.dangerStrong,
                            modifier = Modifier.padding(12.dp),
                        )
                    }
                }
            }

            if (loading && entries.isEmpty()) {
                item(key = "memory_loading") {
                    Row(
                        modifier = Modifier
                            .fillMaxWidth()
                            .padding(vertical = 32.dp),
                        horizontalArrangement = Arrangement.Center,
                        verticalAlignment = Alignment.CenterVertically,
                    ) {
                        DotMatrix(size = 18.dp, color = colors.fox, animated = true)
                    }
                }
            } else if (filteredEntries.isEmpty() && proposals.isEmpty()) {
                item(key = "memory_empty") {
                    BotDetailEmptyStage(
                        icon = KettuIcon.Brain,
                        title = if (trimmed.isNotEmpty()) {
                            KettuStrings.t("No matching memories")
                        } else {
                            KettuStrings.t("No Bot memory yet")
                        },
                        subtitle = if (trimmed.isNotEmpty()) {
                            KettuStrings.t("Try a different search query.")
                        } else {
                            KettuStrings.tf(
                                "Things %@ learns across its chats and work sessions are saved here.",
                                bot.name,
                            )
                        },
                        action = if (trimmed.isEmpty() && canWrite) {
                            {
                                KettuButton(
                                    text = KettuStrings.t("Add memory"),
                                    icon = KettuIcon.Plus,
                                    style = KettuButtonStyle.Primary,
                                    compact = true,
                                    onClick = {
                                        editingEntry = null
                                        editorInitialEdit = true
                                        editorOpen = true
                                    },
                                )
                            }
                        } else null,
                    )
                }
            } else if (filteredEntries.isNotEmpty()) {
                item(key = "entries_hdr") {
                    val countForHeader = totalCount?.takeIf { trimmed.isEmpty() && !botStatus.isBuiltin }
                        ?: filteredEntries.size
                    Text(
                        text = KettuStrings.tf("Shared memory (%lld)", countForHeader.toLong()),
                        style = KettuType.section.copy(fontSize = 13.sp, fontWeight = FontWeight.SemiBold),
                        color = colors.ink3,
                        modifier = Modifier.padding(horizontal = 4.dp),
                    )
                }
                items(LazyListKeyUtils.deduplicateByKey(filteredEntries) { it.id }, key = { "mem_${it.id}" }) { entry ->
                    var menuOpen by remember(entry.id) { mutableStateOf(false) }
                    val cardShape = RoundedCornerShape(14.dp)
                    val entryCanEdit = isOnline && botStatus.canUpdate && !entry.isReadOnly
                    val entryCanDelete = isOnline && botStatus.canDelete && !entry.isReadOnly
                    val validUrl = entry.externalUrl?.takeIf { isValidExternalMemoryUrl(it) }
                    val trailingActions = buildList {
                        if (entryCanEdit) {
                            add(
                                SwipeRowAction(
                                    icon = KettuIcon.Edit,
                                    label = KettuStrings.t("Edit"),
                                    backgroundColor = colors.control,
                                    onClick = {
                                        editingEntry = entry
                                        editorInitialEdit = true
                                        editorOpen = true
                                    },
                                ),
                            )
                        }
                        if (entryCanDelete) {
                            add(
                                SwipeRowAction(
                                    icon = KettuIcon.Trash,
                                    label = KettuStrings.t("Delete"),
                                    backgroundColor = colors.danger,
                                    onClick = { deletingEntry = entry },
                                ),
                            )
                        }
                    }

                    SwipeRevealRow(
                        itemKey = "mem_${entry.id}",
                        openedKey = openedSwipeKey,
                        onOpenedKeyChange = { openedSwipeKey = it },
                        trailingActions = trailingActions,
                        contentBackground = colors.card,
                        idleBackground = Color.Transparent,
                        modifier = Modifier.clip(cardShape),
                    ) { isRevealed, close ->
                        Box {
                            Surface(
                                shape = cardShape,
                                color = colors.card,
                                border = BorderStroke(0.5.dp, colors.line),
                                modifier = Modifier
                                    .fillMaxWidth()
                                    .swipeRevealSemantics()
                                    .combinedClickable(
                                        onClick = {
                                            if (isRevealed) {
                                                close()
                                            } else {
                                                editingEntry = entry
                                                editorInitialEdit = false
                                                editorOpen = true
                                            }
                                        },
                                        onLongClick = {
                                            haptic.performHapticFeedback(HapticFeedbackType.LongPress)
                                            menuOpen = true
                                        },
                                    ),
                            ) {
                                Column(
                                    modifier = Modifier
                                        .fillMaxWidth()
                                        .padding(horizontal = 14.dp, vertical = 12.dp),
                                    verticalArrangement = Arrangement.spacedBy(4.dp),
                                ) {
                                    Row(
                                        modifier = Modifier.fillMaxWidth(),
                                        verticalAlignment = Alignment.CenterVertically,
                                        horizontalArrangement = Arrangement.spacedBy(8.dp),
                                    ) {
                                        Text(
                                            text = entry.title,
                                            style = KettuType.rowTitle.copy(fontSize = 15.sp, fontWeight = FontWeight.SemiBold),
                                            color = colors.ink,
                                            maxLines = 1,
                                            overflow = TextOverflow.Ellipsis,
                                            modifier = Modifier.weight(1f),
                                        )
                                        val updated = BotV2Labels.formatRelativeTime(entry.updatedAt)
                                        if (updated.isNotBlank()) {
                                            Text(text = updated, style = KettuType.tag, color = colors.faint)
                                        }
                                    }
                                    if (entry.description.isNotBlank()) {
                                        Text(
                                            text = entry.description,
                                            style = KettuType.facts,
                                            color = colors.ink2,
                                            maxLines = 2,
                                            overflow = TextOverflow.Ellipsis,
                                        )
                                    } else if (entry.body.isNotBlank()) {
                                        Text(
                                            text = entry.body,
                                            style = KettuType.facts,
                                            color = colors.ink3,
                                            maxLines = 2,
                                            overflow = TextOverflow.Ellipsis,
                                        )
                                    }
                                    if (entry.isReadOnly) {
                                        Spacer(Modifier.height(2.dp))
                                        KettuTag(
                                            text = KettuStrings.t("Read-only"),
                                            color = colors.ink3,
                                            background = colors.subtle,
                                        )
                                    }
                                }
                            }

                            DropdownMenu(
                                expanded = menuOpen,
                                onDismissRequest = { menuOpen = false },
                                containerColor = colors.raised,
                            ) {
                                if (entryCanEdit) {
                                    DropdownMenuItem(
                                        text = { Text(KettuStrings.t("Edit"), style = KettuType.rowTitle.copy(fontSize = 14.5.sp), color = colors.ink) },
                                        leadingIcon = { KettuIconView(icon = KettuIcon.Edit, size = 16.dp, tint = colors.ink) },
                                        onClick = {
                                            menuOpen = false
                                            editingEntry = entry
                                            editorInitialEdit = true
                                            editorOpen = true
                                        },
                                    )
                                }
                                if (validUrl != null) {
                                    DropdownMenuItem(
                                        text = { Text(KettuStrings.t("Open externally"), style = KettuType.rowTitle.copy(fontSize = 14.5.sp), color = colors.ink) },
                                        leadingIcon = { KettuIconView(icon = KettuIcon.OpenLink, size = 16.dp, tint = colors.ink) },
                                        onClick = {
                                            menuOpen = false
                                            openExternalMemoryUrl(context, validUrl)
                                        },
                                    )
                                }
                                DropdownMenuItem(
                                    text = { Text(KettuStrings.t("Copy Markdown"), style = KettuType.rowTitle.copy(fontSize = 14.5.sp), color = colors.ink) },
                                    leadingIcon = { KettuIconView(icon = KettuIcon.Copy, size = 16.dp, tint = colors.ink) },
                                    onClick = {
                                        menuOpen = false
                                        val md = buildString {
                                            append("# ${entry.title}\n")
                                            if (entry.description.isNotBlank()) append("\n_${entry.description}_\n")
                                            if (entry.body.isNotBlank()) append("\n${entry.body}")
                                        }
                                        clipboard.setText(AnnotatedString(md))
                                        app.showToast(KettuStrings.t("Copied"))
                                    },
                                )
                                if (entryCanDelete) {
                                    HorizontalDivider(thickness = 0.5.dp, color = colors.line)
                                    DropdownMenuItem(
                                        text = { Text(KettuStrings.t("Delete"), style = KettuType.rowTitle.copy(fontSize = 14.5.sp), color = colors.dangerStrong) },
                                        leadingIcon = { KettuIconView(icon = KettuIcon.Trash, size = 16.dp, tint = colors.dangerStrong) },
                                        onClick = {
                                            menuOpen = false
                                            deletingEntry = entry
                                        },
                                    )
                                }
                            }
                        }
                    }
                }

                if (!botStatus.isBuiltin && hasMore) {
                    item(key = "bot_memory_load_more") {
                        KettuButton(
                            text = if (loadingMore) KettuStrings.t("Loading…") else KettuStrings.t("Load more"),
                            style = KettuButtonStyle.Subtle,
                            enabled = !loadingMore,
                            modifier = Modifier.fillMaxWidth(),
                            onClick = ::loadMore,
                        )
                    }
                }
            }
        }

        // Precedence footer & link to HostMemoryPage
        item(key = "memory_footer") {
            Column(
                modifier = Modifier
                    .fillMaxWidth()
                    .padding(top = 6.dp),
                verticalArrangement = Arrangement.spacedBy(10.dp),
            ) {
                Surface(
                    shape = RoundedCornerShape(14.dp),
                    color = colors.card,
                    border = BorderStroke(0.5.dp, colors.line),
                    modifier = Modifier
                        .fillMaxWidth()
                        .clip(RoundedCornerShape(14.dp))
                        .clickable {
                            onNavigate(AppRoute.HostManage(host.id, HostManagePage.Memory))
                        },
                ) {
                    Row(
                        modifier = Modifier
                            .fillMaxWidth()
                            .padding(horizontal = 14.dp, vertical = 12.dp),
                        verticalAlignment = Alignment.CenterVertically,
                        horizontalArrangement = Arrangement.spacedBy(10.dp),
                    ) {
                        KettuIconView(icon = KettuIcon.Brain, size = 17.dp, tint = colors.ink2)
                        Column(modifier = Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(1.dp)) {
                            Text(
                                text = KettuStrings.t("All memories on this computer"),
                                style = KettuType.rowTitle.copy(fontSize = 14.5.sp),
                                color = colors.ink,
                            )
                            Text(
                                text = KettuStrings.t("Manage project and global memory"),
                                style = KettuType.tag,
                                color = colors.ink3,
                            )
                        }
                        KettuIconView(icon = KettuIcon.ChevronRight, size = 14.dp, tint = colors.faint)
                    }
                }

                Text(
                    text = KettuStrings.tf(
                        "Precedence: Project › %@ › Global. Memories saved directly from your personal chats apply right away; outside group chats ask first.",
                        bot.name,
                    ),
                    style = KettuType.tag.copy(lineHeight = 16.sp),
                    color = colors.ink3,
                    modifier = Modifier.padding(horizontal = 4.dp),
                )
            }
        }
    }

    if (editorOpen) {
        MemoryEditorSheet(
            host = host,
            scope = memoryScope,
            existing = editingEntry,
            initialEditMode = editorInitialEdit,
            layerStatus = botStatus,
            globalLayerStatus = globalStatus,
            providerName = providerName,
            onOpenProvider = if (!botStatus.isBuiltin) {
                {
                    editorOpen = false
                    openBotMemorySource()
                }
            } else null,
            onDismiss = { editorOpen = false },
            onSaved = {
                editorOpen = false
                reload()
            },
            onDeleted = {
                editorOpen = false
                reload()
            },
            onMovedToGlobal = {
                editorOpen = false
                reload()
            },
        )
    }

    deletingEntry?.let { target ->
        AlertDialog(
            onDismissRequest = { deletingEntry = null },
            containerColor = colors.card,
            title = { Text(KettuStrings.t("Delete this memory?"), style = KettuType.navTitle, color = colors.ink) },
            text = { Text(target.title, style = KettuType.facts, color = colors.ink2) },
            dismissButton = {
                TextButton(onClick = { deletingEntry = null }) {
                    Text(KettuStrings.t("Cancel"), color = colors.ink2)
                }
            },
            confirmButton = {
                TextButton(
                    onClick = {
                        val id = target.id
                        deletingEntry = null
                        scope.launch {
                            runCatching { host.client.removeMemory(memoryScope, id) }
                                .onSuccess { reload() }
                                .onFailure { app.showToast(it.message ?: KettuStrings.t("Delete failed")) }
                        }
                    },
                ) {
                    Text(KettuStrings.t("Delete"), color = colors.dangerStrong)
                }
            },
        )
    }
}

@Composable
private fun BotMemoryProposalCard(
    proposal: BotMemoryProposal,
    busy: Boolean,
    canRemember: Boolean,
    canSkip: Boolean,
    onAnswer: (remember: Boolean) -> Unit,
) {
    val colors = Palette.colors
    Surface(
        modifier = Modifier.fillMaxWidth(),
        shape = RoundedCornerShape(14.dp),
        color = colors.card,
        border = BorderStroke(1.dp, colors.attRing),
    ) {
        Column(
            modifier = Modifier
                .fillMaxWidth()
                .padding(13.dp),
            verticalArrangement = Arrangement.spacedBy(8.dp),
        ) {
            Row(
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.spacedBy(6.dp),
            ) {
                KettuIconView(icon = KettuIcon.Brain, size = 15.dp, tint = colors.att)
                Text(
                    text = KettuStrings.t("Bot memory · proposed from an outside chat"),
                    style = KettuType.tag.copy(fontWeight = FontWeight.Medium),
                    color = colors.att,
                    modifier = Modifier.weight(1f),
                )
            }
            Text(
                text = proposal.title.ifBlank { KettuStrings.t("Memory proposal") },
                style = KettuType.rowTitle.copy(fontSize = 15.sp, fontWeight = FontWeight.SemiBold),
                color = colors.ink,
            )
            if (proposal.description.isNotBlank()) {
                Text(
                    text = proposal.description,
                    style = KettuType.facts,
                    color = colors.ink2,
                )
            }
            Row(
                modifier = Modifier.fillMaxWidth(),
                horizontalArrangement = Arrangement.spacedBy(8.dp),
            ) {
                KettuButton(
                    text = KettuStrings.t("Skip"),
                    style = KettuButtonStyle.Subtle,
                    compact = true,
                    enabled = canSkip,
                    modifier = Modifier.weight(1f),
                    onClick = { onAnswer(false) },
                )
                KettuButton(
                    text = if (busy) KettuStrings.t("Saving…") else KettuStrings.t("Remember"),
                    icon = KettuIcon.Check,
                    style = KettuButtonStyle.Primary,
                    compact = true,
                    enabled = canRemember,
                    modifier = Modifier.weight(1.2f),
                    onClick = { onAnswer(true) },
                )
            }
        }
    }
}
