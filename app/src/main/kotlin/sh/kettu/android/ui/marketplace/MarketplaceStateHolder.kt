package cn.sparkon.tutti.ui.marketplace

import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Job
import kotlinx.coroutines.TimeoutCancellationException
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.flow.update
import kotlinx.coroutines.launch
import cn.sparkon.tutti.app.KettuStrings
import cn.sparkon.tutti.app.MarketTabKind
import cn.sparkon.tutti.app.runCatchingActive
import sh.kettu.kit.model.AgentOwnPlugins
import sh.kettu.kit.model.BuiltInSkill
import sh.kettu.kit.model.CatalogServer
import sh.kettu.kit.model.CommunityDirectory
import sh.kettu.kit.model.CommunityInstalled
import sh.kettu.kit.model.CommunityItem
import sh.kettu.kit.model.InstalledKettuPlugin
import sh.kettu.kit.model.MarketCatalog
import sh.kettu.kit.model.MarketConnection
import sh.kettu.kit.model.MarketPublished
import sh.kettu.kit.model.MarketSettings
import sh.kettu.kit.model.MarketSkills
import sh.kettu.kit.model.McpCheck
import sh.kettu.kit.model.McpDiscovery
import sh.kettu.kit.model.McpServerInsight
import sh.kettu.kit.model.McpStatus
import sh.kettu.kit.model.McpTerminalRow
import sh.kettu.kit.model.McpToolChanges
import sh.kettu.kit.model.SkillUpdateInfo
import sh.kettu.kit.model.WorkflowEntry

/** Maps a route-level filter string into a Discover category filter chip. */
internal fun parseDiscoverFilter(raw: String?): DiscoverKindFilter = when (raw?.lowercase()) {
    "plugins" -> DiscoverKindFilter.Plugins
    "skills" -> DiscoverKindFilter.Skills
    "mcp" -> DiscoverKindFilter.Mcp
    "workflows" -> DiscoverKindFilter.Workflows
    "themes", "theme" -> DiscoverKindFilter.Themes
    else -> DiscoverKindFilter.All
}

/** Maps a route-level filter string into an Installed category filter chip. */
internal fun parseInstalledFilter(raw: String?): InstalledKindFilter = when (raw?.lowercase()) {
    "plugins" -> InstalledKindFilter.Plugins
    "mcp" -> InstalledKindFilter.Mcp
    "skills" -> InstalledKindFilter.Skills
    "workflows" -> InstalledKindFilter.Workflows
    "themes", "theme" -> InstalledKindFilter.Themes
    else -> InstalledKindFilter.All
}

/** Maps a Discover category filter into the host's `marketCommunity` `kind` parameter. */
internal fun discoverKindQueryParam(filter: DiscoverKindFilter): String? = when (filter) {
    DiscoverKindFilter.Plugins -> "agent-plugin"
    DiscoverKindFilter.Skills -> "skill"
    DiscoverKindFilter.Mcp -> "mcp-server"
    DiscoverKindFilter.Workflows -> "workflow"
    DiscoverKindFilter.Themes -> "theme"
    DiscoverKindFilter.All -> null
}

/** Normalized `(query, kind)` key tracking which Discover community dataset is currently cached. */
internal data class MarketplaceCommunityQuery(
    val query: String,
    val kind: String?,
)

/** Accepted community pagination request bound to host identity, normalized query, cursor, and epoch. */
internal data class MarketplaceCommunityLoadMoreRequest(
    val hostId: String,
    val query: MarketplaceCommunityQuery,
    val cursor: String,
    val epoch: Long,
) {
    val queryParam: String?
        get() = query.query.ifBlank { null }

    val kindParam: String?
        get() = query.kind
}

/** The end of the community list: more to ask for, a page on its way, or why one did not come. */
internal sealed interface CommunityFooter {
    data object More : CommunityFooter
    data object Loading : CommunityFooter
    data class Failed(val message: String) : CommunityFooter
}

/** Search covers every kind, so that the count on each chip is right. */
private fun communityQueryFor(searchQuery: String, discoverFilter: DiscoverKindFilter): MarketplaceCommunityQuery {
    val trimmed = searchQuery.trim()
    return MarketplaceCommunityQuery(
        query = trimmed,
        kind = if (trimmed.isNotEmpty()) null else discoverKindQueryParam(discoverFilter),
    )
}

/** Saved LazyColumn scroll offset for a Marketplace space. */
internal data class MarketplaceScrollPosition(
    val index: Int = 0,
    val offset: Int = 0,
)

/** Determines what network work (if any) is needed when Marketplace mounts or switches hosts. */
internal enum class MarketplaceEntryLoadAction {
    NONE,
    FULL_LOAD,
    REFRESH_INSTALLED_ONLY,
}

/** Retained per-host UI state and fetched datasets for Marketplace. */
internal data class MarketplaceUiSnapshot(
    val selectedTab: MarketTabKind = MarketTabKind.Discover,
    val searchQuery: String = "",
    val discoverFilter: DiscoverKindFilter = DiscoverKindFilter.All,
    val expandedDiscoverSection: DiscoverSectionId? = null,
    val installedFilter: InstalledKindFilter = InstalledKindFilter.All,
    val discoverScroll: MarketplaceScrollPosition = MarketplaceScrollPosition(),
    val installedScroll: MarketplaceScrollPosition = MarketplaceScrollPosition(),

    // Core Marketplace datasets
    val catalog: MarketCatalog? = null,
    val searchResults: List<CatalogServer>? = null,
    val skillsCatalog: MarketSkills? = null,
    val community: CommunityDirectory? = null,
    val communityItems: List<CommunityItem> = emptyList(),
    val communityYours: List<CommunityItem> = emptyList(),
    val communityNext: String? = null,
    val loadingMoreCommunity: Boolean = false,
    /** Why the last page of the community list could not be read, for beside the button that asks for it. */
    val communityError: String? = null,
    /** Raised to read the first page again. */
    val communityRetry: Int = 0,
    val communityQueryEpoch: Long = 0L,
    val communityInstalledState: CommunityInstalled? = null,

    val settings: MarketSettings = MarketSettings(),
    val connections: Map<String, MarketConnection> = emptyMap(),
    val keyNames: Map<String, List<String>> = emptyMap(),
    val mcpStatus: McpStatus? = null,
    val mcpChecks: Map<String, McpCheck> = emptyMap(),
    val mcpInsights: Map<String, McpServerInsight> = emptyMap(),
    val mcpToolChanges: Map<String, McpToolChanges> = emptyMap(),
    val mcpDiscovery: McpDiscovery? = null,
    val mcpTerminalRows: List<McpTerminalRow> = emptyList(),

    val installedPlugins: List<InstalledKettuPlugin> = emptyList(),
    val ownPlugins: AgentOwnPlugins? = null,
    val builtInSkills: List<BuiltInSkill> = emptyList(),
    val skillUpdates: List<SkillUpdateInfo> = emptyList(),
    val updatingAll: Boolean = false,
    val published: MarketPublished? = null,
    val workflowList: List<WorkflowEntry> = emptyList(),

    val hasLoadedOnce: Boolean = false,
    val loading: Boolean = true,
    val refreshing: Boolean = false,
    val error: String? = null,
    val installingKeys: Set<String> = emptySet(),
    val lastFetchedCommunityQuery: MarketplaceCommunityQuery? = null,
    val lastFetchedSearchQuery: String? = null,
    val installedDirty: Boolean = false,
    val catalogDirty: Boolean = false,
    val lastLoadedConnectionEpoch: Long = -1L,
) {
    /** The community list the Discover controls ask for. */
    val desiredCommunityQuery: MarketplaceCommunityQuery
        get() = communityQueryFor(searchQuery, discoverFilter)

    /** Whether the list still holds what an earlier category or search returned. */
    val communityFirstPageMissing: Boolean
        get() = hasLoadedOnce && lastFetchedCommunityQuery != desiredCommunityQuery

    /** What stands below the community list; null when all of it is there. */
    val communityFooter: CommunityFooter?
        get() = when {
            !communityFirstPageMissing && communityNext.isNullOrBlank() -> null
            loadingMoreCommunity || refreshing -> CommunityFooter.Loading
            communityError != null -> CommunityFooter.Failed(communityError)
            communityFirstPageMissing -> CommunityFooter.Loading
            else -> CommunityFooter.More
        }

    fun scrollPositionFor(tab: MarketTabKind): MarketplaceScrollPosition = when (tab) {
        MarketTabKind.Discover -> discoverScroll
        MarketTabKind.Installed -> installedScroll
    }
}

/**
 * Host-scoped retained state holder for Marketplace so pushing item detail routes and returning
 * via Back preserves tab, filter, search, scroll position, and fetched catalog/installed caches
 * without resetting to loading or refetching unnecessarily.
 */
internal class MarketplaceStateHolder {
    private val _state = MutableStateFlow(MarketplaceUiSnapshot())
    val state: StateFlow<MarketplaceUiSnapshot> = _state.asStateFlow()

    private val navLock = Any()
    private var returningFromChild: Boolean = false
    private var retainedActiveHostId: String? = null

    private val paginationJobLock = Any()
    private var loadMoreCommunityJob: Job? = null

    /** Records that Marketplace navigated forward to a detail/child route for [activeHostId]. */
    fun markNavigatedToChild(activeHostId: String) {
        synchronized(navLock) {
            returningFromChild = true
            retainedActiveHostId = activeHostId
        }
    }

    /**
     * Resolves the active host ID when Marketplace mounts and reports whether this mount is a
     * Back return from a pushed child/detail screen.
     */
    fun consumeEntryHostId(routeHostId: String): Pair<String, Boolean> = synchronized(navLock) {
        if (returningFromChild) {
            returningFromChild = false
            (retainedActiveHostId ?: routeHostId) to true
        } else {
            retainedActiveHostId = null
            routeHostId to false
        }
    }

    /**
     * Reconciles route entry parameters with retained state:
     * - Returning from a child/detail route leaves tab, filters, search, scroll, and caches untouched.
     * - Fresh entry applies [initialTab] / [initialFilter] and resets transient navigation controls
     *   while retaining previously fetched datasets so cached items display immediately.
     */
    fun onEnter(
        initialTab: MarketTabKind,
        initialFilter: String?,
        isReturningFromChild: Boolean,
    ) {
        if (isReturningFromChild) return
        val nextDiscoverFilter = parseDiscoverFilter(initialFilter)
        val nextInstalledFilter = parseInstalledFilter(initialFilter)
        _state.update { cur ->
            cur.copy(
                selectedTab = initialTab,
                searchQuery = "",
                discoverFilter = nextDiscoverFilter,
                expandedDiscoverSection = null,
                installedFilter = nextInstalledFilter,
                discoverScroll = MarketplaceScrollPosition(),
                installedScroll = MarketplaceScrollPosition(),
                loadingMoreCommunity = false,
                communityError = null,
                communityQueryEpoch = cur.communityQueryEpoch + 1L,
                loading = !cur.hasLoadedOnce,
                error = null,
            )
        }
        cancelInFlightCommunityLoadMore()
    }

    /** Computes the normalized community query key for [searchQuery] and [discoverFilter]. */
    fun desiredCommunityQuery(
        searchQuery: String,
        discoverFilter: DiscoverKindFilter,
    ): MarketplaceCommunityQuery = communityQueryFor(searchQuery, discoverFilter)

    /**
     * Determines whether mounting or switching to this host requires a full load, an installed-only
     * silent refresh (after a detail-screen mutation or reconnect), or no network fetch at all.
     */
    fun resolveEntryLoadAction(connectionEpoch: Long): MarketplaceEntryLoadAction {
        val cur = _state.value
        if (!cur.hasLoadedOnce || cur.catalogDirty) {
            return MarketplaceEntryLoadAction.FULL_LOAD
        }
        val epochChanged = cur.lastLoadedConnectionEpoch >= 0L && cur.lastLoadedConnectionEpoch != connectionEpoch
        if (cur.installedDirty || epochChanged) {
            return MarketplaceEntryLoadAction.REFRESH_INSTALLED_ONLY
        }
        return MarketplaceEntryLoadAction.NONE
    }

    /**
     * Returns true only when [searchQuery] or [discoverFilter] differs from the dataset already
     * cached on this host, avoiding redundant refetches and pagination resets on Back return.
     */
    fun shouldFetchDiscoverQuery(
        searchQuery: String,
        discoverFilter: DiscoverKindFilter,
    ): Boolean {
        val cur = _state.value
        if (!cur.hasLoadedOnce || cur.loading) return false
        val trimmed = searchQuery.trim()
        val expected = desiredCommunityQuery(trimmed, discoverFilter)
        val communityMatches = cur.lastFetchedCommunityQuery == expected
        val searchMatches = if (trimmed.isEmpty()) {
            cur.searchResults == null
        } else {
            cur.lastFetchedSearchQuery == trimmed
        }
        return !(communityMatches && searchMatches)
    }

    fun update(transform: (MarketplaceUiSnapshot) -> MarketplaceUiSnapshot) {
        _state.update(transform)
    }

    /** Shows why something the user started failed. Leaving the page while it runs is not a failure. */
    fun showFailure(err: Throwable, fallback: String? = null) {
        if (err is CancellationException && err !is TimeoutCancellationException) return
        _state.update { it.copy(error = err.message ?: fallback) }
    }

    fun setSelectedTab(tab: MarketTabKind) {
        _state.update { cur -> if (cur.selectedTab == tab) cur else cur.copy(selectedTab = tab) }
    }

    fun setSearchQuery(query: String) {
        var changed = false
        _state.update { cur ->
            changed = false
            if (cur.searchQuery == query) {
                cur
            } else {
                changed = true
                cur.copy(
                    searchQuery = query,
                    loadingMoreCommunity = false,
                    communityError = null,
                    communityQueryEpoch = cur.communityQueryEpoch + 1L,
                )
            }
        }
        if (changed) {
            cancelInFlightCommunityLoadMore()
        }
    }

    fun setDiscoverFilter(filter: DiscoverKindFilter) {
        var changed = false
        _state.update { cur ->
            changed = false
            if (cur.discoverFilter == filter) {
                cur
            } else {
                changed = true
                cur.copy(
                    discoverFilter = filter,
                    loadingMoreCommunity = false,
                    communityError = null,
                    communityQueryEpoch = cur.communityQueryEpoch + 1L,
                )
            }
        }
        if (changed) {
            cancelInFlightCommunityLoadMore()
        }
    }

    /** Cancels any active community pagination coroutine without mutating state. */
    fun cancelInFlightCommunityLoadMore() {
        val active = synchronized(paginationJobLock) {
            val prev = loadMoreCommunityJob
            loadMoreCommunityJob = null
            prev
        }
        active?.cancel()
    }

    /**
     * Invalidates the active community pagination epoch, clears [MarketplaceUiSnapshot.loadingMoreCommunity],
     * and cancels any in-flight pagination coroutine (e.g. on host switch, reload, or screen exit).
     */
    fun cancelCommunityPagination() {
        _state.update { cur ->
            cur.copy(
                loadingMoreCommunity = false,
                communityQueryEpoch = cur.communityQueryEpoch + 1L,
            )
        }
        cancelInFlightCommunityLoadMore()
    }

    /**
     * Replaces the cached first-page community dataset for [query] if it still matches the current
     * Discover controls, advancing the query epoch and cancelling any in-flight pagination job.
     * Returns true when applied, false when [query] has already been superseded.
     */
    fun applyCommunityPrimaryPage(
        query: MarketplaceCommunityQuery,
        searchQuery: String?,
        page: CommunityDirectory,
    ): Boolean {
        var applied = false
        _state.update { cur ->
            applied = false
            if (desiredCommunityQuery(cur.searchQuery, cur.discoverFilter) != query) {
                return@update cur
            }
            applied = true
            cur.copy(
                community = page,
                communityItems = page.items,
                communityYours = page.yours,
                communityNext = page.next,
                loadingMoreCommunity = false,
                communityError = null,
                communityQueryEpoch = cur.communityQueryEpoch + 1L,
                lastFetchedCommunityQuery = query,
                lastFetchedSearchQuery = searchQuery,
            )
        }
        if (applied) {
            cancelInFlightCommunityLoadMore()
        }
        return applied
    }

    /**
     * Reads the first page for [query] and shows it, or why it could not be read. Returns the page
     * once it is shown, null when it failed or the controls ask for something else by now.
     */
    suspend fun loadCommunityFirstPage(
        query: MarketplaceCommunityQuery,
        fetchPage: suspend (query: String?, kind: String?) -> CommunityDirectory,
    ): CommunityDirectory? {
        updateForQuery(query) { it.copy(communityError = null) }
        val page = runCatchingActive { fetchPage(query.query.ifBlank { null }, query.kind) }.getOrElse { err ->
            updateForQuery(query) { it.copy(communityError = communityFailureWords(err.message)) }
            return null
        }
        return page.takeIf {
            applyCommunityPrimaryPage(query = query, searchQuery = query.query.ifEmpty { null }, page = it)
        }
    }

    private fun updateForQuery(
        query: MarketplaceCommunityQuery,
        change: (MarketplaceUiSnapshot) -> MarketplaceUiSnapshot,
    ) = _state.update { cur -> if (cur.desiredCommunityQuery == query) change(cur) else cur }

    /** Has the page read the first page again when it is missing. False when it is there. */
    fun retryCommunityFirstPage(): Boolean {
        if (!_state.value.communityFirstPageMissing) return false
        _state.update { it.copy(communityRetry = it.communityRetry + 1, communityError = null) }
        return true
    }

    /**
     * Atomically claims the next community pagination request for [hostId].
     * Returns null when a pagination request or full load is already in flight, no cursor exists,
     * or the cached cursor belongs to a different query than the current Discover controls.
     */
    fun beginLoadMoreCommunity(hostId: String): MarketplaceCommunityLoadMoreRequest? {
        var accepted: MarketplaceCommunityLoadMoreRequest? = null
        _state.update { cur ->
            accepted = null
            if (cur.loadingMoreCommunity || cur.loading || cur.refreshing) return@update cur
            val cursor = cur.communityNext?.takeIf { it.isNotBlank() } ?: return@update cur
            val desired = desiredCommunityQuery(cur.searchQuery, cur.discoverFilter)
            if (cur.lastFetchedCommunityQuery != null && cur.lastFetchedCommunityQuery != desired) {
                return@update cur
            }
            val request = MarketplaceCommunityLoadMoreRequest(
                hostId = hostId,
                query = desired,
                cursor = cursor,
                epoch = cur.communityQueryEpoch,
            )
            accepted = request
            cur.copy(loadingMoreCommunity = true, communityError = null)
        }
        return accepted
    }

    /**
     * Appends [page] for [request] only when [activeHostId], query epoch, cursor, and desired
     * community query still match. Stale responses are discarded without polluting the new dataset.
     */
    fun completeLoadMoreCommunitySuccess(
        request: MarketplaceCommunityLoadMoreRequest,
        activeHostId: String,
        page: CommunityDirectory,
    ): Boolean {
        var applied = false
        _state.update { cur ->
            applied = false
            if (cur.communityQueryEpoch != request.epoch) return@update cur
            if (
                activeHostId != request.hostId ||
                !cur.loadingMoreCommunity ||
                cur.communityNext != request.cursor ||
                desiredCommunityQuery(cur.searchQuery, cur.discoverFilter) != request.query
            ) {
                return@update if (cur.loadingMoreCommunity) cur.copy(loadingMoreCommunity = false) else cur
            }
            applied = true
            cur.copy(
                communityItems = (cur.communityItems + page.items).distinctBy { it.id },
                communityYours = if (page.yours.isNotEmpty()) {
                    (cur.communityYours + page.yours).distinctBy { it.id }
                } else {
                    cur.communityYours
                },
                communityNext = page.next,
                loadingMoreCommunity = false,
            )
        }
        return applied
    }

    /**
     * Records pagination failure for [request] only if it still belongs to the active host, query,
     * and epoch so stale errors cannot overwrite a newer query's error or loading state.
     */
    fun completeLoadMoreCommunityFailure(
        request: MarketplaceCommunityLoadMoreRequest,
        activeHostId: String,
        errorMessage: String?,
    ) {
        _state.update { cur ->
            if (cur.communityQueryEpoch != request.epoch) return@update cur
            if (
                activeHostId != request.hostId ||
                desiredCommunityQuery(cur.searchQuery, cur.discoverFilter) != request.query
            ) {
                return@update if (cur.loadingMoreCommunity) cur.copy(loadingMoreCommunity = false) else cur
            }
            cur.copy(
                loadingMoreCommunity = false,
                communityError = communityFailureWords(errorMessage),
            )
        }
    }

    private fun communityFailureWords(message: String?): String =
        message?.takeIf { it.isNotBlank() } ?: KettuStrings.t("Could not load Marketplace")

    /** Clears [MarketplaceUiSnapshot.loadingMoreCommunity] if [request] still owns the active epoch. */
    fun cancelLoadMoreCommunity(request: MarketplaceCommunityLoadMoreRequest) {
        _state.update { cur ->
            if (cur.communityQueryEpoch != request.epoch || !cur.loadingMoreCommunity) {
                cur
            } else {
                cur.copy(loadingMoreCommunity = false)
            }
        }
    }

    /**
     * Launches a single guarded community pagination request using [desiredCommunityQuery]
     * parameters. Concurrent calls while a page is in flight are ignored; query, filter, or host
     * changes cancel the active coroutine and reject late responses via epoch and host checks.
     */
    fun loadMoreCommunity(
        scope: CoroutineScope,
        hostId: String,
        activeHostId: () -> String,
        fetchPage: suspend (query: String?, kind: String?, cursor: String) -> CommunityDirectory,
        onPageApplied: (CommunityDirectory) -> Unit = {},
    ): Job? {
        val request = beginLoadMoreCommunity(hostId) ?: return null
        val job = scope.launch {
            try {
                val more = fetchPage(request.queryParam, request.kindParam, request.cursor)
                // A computer that could not reach the Marketplace answers with the reason and no page.
                if (more.error != null) {
                    completeLoadMoreCommunityFailure(
                        request = request,
                        activeHostId = activeHostId(),
                        errorMessage = more.error,
                    )
                    return@launch
                }
                val applied = completeLoadMoreCommunitySuccess(
                    request = request,
                    activeHostId = activeHostId(),
                    page = more,
                )
                if (applied) {
                    onPageApplied(more)
                }
            } catch (err: Throwable) {
                // A timeout is a failure to show; leaving the page or the category is not.
                if (err is CancellationException && err !is TimeoutCancellationException) {
                    cancelLoadMoreCommunity(request)
                    throw err
                }
                completeLoadMoreCommunityFailure(
                    request = request,
                    activeHostId = activeHostId(),
                    errorMessage = err.message,
                )
            }
        }
        attachLoadMoreJob(job, request.epoch)
        return job
    }

    private fun attachLoadMoreJob(job: Job, requestEpoch: Long) {
        if (job.isCompleted) return
        val shouldCancel = synchronized(paginationJobLock) {
            if (_state.value.communityQueryEpoch != requestEpoch) {
                true
            } else {
                loadMoreCommunityJob?.cancel()
                loadMoreCommunityJob = job
                false
            }
        }
        if (shouldCancel) {
            job.cancel()
            return
        }
        job.invokeOnCompletion {
            synchronized(paginationJobLock) {
                if (loadMoreCommunityJob === job) {
                    loadMoreCommunityJob = null
                }
            }
        }
    }

    fun setExpandedDiscoverSection(section: DiscoverSectionId?) {
        _state.update { cur ->
            if (cur.expandedDiscoverSection == section) cur else cur.copy(expandedDiscoverSection = section)
        }
    }

    fun setInstalledFilter(filter: InstalledKindFilter) {
        _state.update { cur -> if (cur.installedFilter == filter) cur else cur.copy(installedFilter = filter) }
    }

    fun saveScrollPosition(tab: MarketTabKind, index: Int, offset: Int) {
        val next = MarketplaceScrollPosition(index = index.coerceAtLeast(0), offset = offset.coerceAtLeast(0))
        _state.update { cur ->
            when (tab) {
                MarketTabKind.Discover -> if (cur.discoverScroll == next) cur else cur.copy(discoverScroll = next)
                MarketTabKind.Installed -> if (cur.installedScroll == next) cur else cur.copy(installedScroll = next)
            }
        }
    }

    /** Flags that installed/connection state changed on a detail screen and should refresh silently on return. */
    fun markInstalledDirty() {
        _state.update { cur -> if (cur.installedDirty) cur else cur.copy(installedDirty = true) }
    }

    /** Flags that catalog/published listings changed (e.g. publish/delete) and need a full reload on return. */
    fun markCatalogDirty() {
        _state.update { cur ->
            if (cur.catalogDirty && cur.installedDirty) cur else cur.copy(catalogDirty = true, installedDirty = true)
        }
    }

    /** Applies a live connection update directly into the retained cache. */
    fun applyConnectionChange(serverId: String, connection: MarketConnection) {
        _state.update { cur ->
            cur.copy(connections = cur.connections + (serverId to connection))
        }
    }

    /** Applies a live MCP health check update directly into the retained cache. */
    fun applyMcpCheckChange(serverId: String, check: McpCheck) {
        _state.update { cur ->
            cur.copy(mcpChecks = cur.mcpChecks + (serverId to check))
        }
    }

    /** Applies a live MCP tool-change diff directly into the retained cache. */
    fun applyMcpToolChanges(serverId: String, changes: McpToolChanges?) {
        _state.update { cur ->
            val next = if (changes == null) cur.mcpToolChanges - serverId else cur.mcpToolChanges + (serverId to changes)
            cur.copy(mcpToolChanges = next)
        }
    }
}
