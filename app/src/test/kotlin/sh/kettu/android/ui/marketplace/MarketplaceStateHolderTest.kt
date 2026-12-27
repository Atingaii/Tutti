package cn.sparkon.tutti.ui.marketplace

import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.withTimeout
import kotlinx.coroutines.awaitCancellation
import kotlinx.coroutines.ExperimentalCoroutinesApi
import kotlinx.coroutines.test.advanceUntilIdle
import kotlinx.coroutines.test.runTest
import org.junit.jupiter.api.Assertions.assertEquals
import org.junit.jupiter.api.Assertions.assertFalse
import org.junit.jupiter.api.Assertions.assertNotNull
import org.junit.jupiter.api.Assertions.assertNull
import org.junit.jupiter.api.Assertions.assertTrue
import org.junit.jupiter.api.Test
import cn.sparkon.tutti.app.MarketTabKind
import sh.kettu.kit.model.CommunityDirectory
import sh.kettu.kit.model.CommunityItem
import sh.kettu.kit.model.MarketCatalog
import sh.kettu.kit.model.MarketConnection
import sh.kettu.kit.model.McpToolChanges

class MarketplaceStateHolderTest {

    private fun communityItem(id: String, name: String, kind: String = "skill"): CommunityItem =
        CommunityItem(
            id = id,
            handle = "kettu",
            slug = id,
            name = name,
            kind = kind,
        )

    private fun seedLoadedState(
        holder: MarketplaceStateHolder,
        connectionEpoch: Long = 1L,
        searchQuery: String = "",
        discoverFilter: DiscoverKindFilter = DiscoverKindFilter.All,
    ) {
        val items = listOf(
            communityItem("skill-1", "Git Helper"),
            communityItem("skill-2", "PR Reviewer"),
        )
        val expectedQuery = holder.desiredCommunityQuery(searchQuery, discoverFilter)
        holder.update { cur ->
            cur.copy(
                catalog = MarketCatalog(fetchedAt = 1_000.0),
                community = CommunityDirectory(items = items, next = "cursor-page-2"),
                communityItems = items,
                communityNext = "cursor-page-2",
                hasLoadedOnce = true,
                loading = false,
                refreshing = false,
                error = null,
                installedDirty = false,
                catalogDirty = false,
                lastLoadedConnectionEpoch = connectionEpoch,
                lastFetchedCommunityQuery = expectedQuery,
                lastFetchedSearchQuery = searchQuery.trim().ifEmpty { null },
            )
        }
    }

    @Test
    fun `returning from item detail preserves tab, filters, search, scroll, and cached data without refetching`() {
        val holder = MarketplaceStateHolder()

        // Initial fresh open on host-1.
        val (firstHostId, firstReturning) = holder.consumeEntryHostId("host-1")
        assertEquals("host-1", firstHostId)
        assertFalse(firstReturning)
        holder.onEnter(MarketTabKind.Discover, initialFilter = null, isReturningFromChild = false)
        assertEquals(MarketplaceEntryLoadAction.FULL_LOAD, holder.resolveEntryLoadAction(connectionEpoch = 1L))

        // Populate fetched catalog + paginated items and mutate UI state.
        holder.setSelectedTab(MarketTabKind.Installed)
        holder.setInstalledFilter(InstalledKindFilter.Skills)
        holder.setDiscoverFilter(DiscoverKindFilter.Skills)
        holder.setSearchQuery("git")
        holder.setExpandedDiscoverSection(DiscoverSectionId.Development)
        holder.saveScrollPosition(MarketTabKind.Discover, index = 9, offset = 240)
        holder.saveScrollPosition(MarketTabKind.Installed, index = 4, offset = 112)
        seedLoadedState(
            holder = holder,
            connectionEpoch = 1L,
            searchQuery = "git",
            discoverFilter = DiscoverKindFilter.Skills,
        )

        // Navigate to detail screen and press Back.
        holder.markNavigatedToChild("host-1")
        val (returnedHostId, isReturning) = holder.consumeEntryHostId("host-1")
        assertEquals("host-1", returnedHostId)
        assertTrue(isReturning)
        holder.onEnter(MarketTabKind.Discover, initialFilter = null, isReturningFromChild = isReturning)

        val snap = holder.state.value
        assertEquals(MarketTabKind.Installed, snap.selectedTab)
        assertEquals(InstalledKindFilter.Skills, snap.installedFilter)
        assertEquals(DiscoverKindFilter.Skills, snap.discoverFilter)
        assertEquals("git", snap.searchQuery)
        assertEquals(DiscoverSectionId.Development, snap.expandedDiscoverSection)
        assertEquals(MarketplaceScrollPosition(9, 240), snap.scrollPositionFor(MarketTabKind.Discover))
        assertEquals(MarketplaceScrollPosition(4, 112), snap.scrollPositionFor(MarketTabKind.Installed))
        assertEquals(2, snap.communityItems.size)
        assertEquals("cursor-page-2", snap.communityNext)
        assertFalse(snap.loading)

        // Neither core reload nor discover query effect refetches cached data on Back return.
        assertEquals(MarketplaceEntryLoadAction.NONE, holder.resolveEntryLoadAction(connectionEpoch = 1L))
        assertFalse(holder.shouldFetchDiscoverQuery(snap.searchQuery, snap.discoverFilter))
    }

    @Test
    fun `detail-screen install mutation or reconnect triggers installed-only refresh while keeping cache`() {
        val holder = MarketplaceStateHolder()
        seedLoadedState(holder, connectionEpoch = 1L)

        // Installing/uninstalling an item in detail marks installed state dirty.
        holder.markInstalledDirty()
        assertEquals(
            MarketplaceEntryLoadAction.REFRESH_INSTALLED_ONLY,
            holder.resolveEntryLoadAction(connectionEpoch = 1L),
        )
        // Cached catalog & list items remain immediately visible without reverting to loading.
        assertFalse(holder.state.value.loading)
        assertEquals(2, holder.state.value.communityItems.size)

        // Clearing installedDirty returns to NONE until connection epoch changes (host reconnect).
        holder.update { it.copy(installedDirty = false) }
        assertEquals(MarketplaceEntryLoadAction.NONE, holder.resolveEntryLoadAction(connectionEpoch = 1L))
        assertEquals(
            MarketplaceEntryLoadAction.REFRESH_INSTALLED_ONLY,
            holder.resolveEntryLoadAction(connectionEpoch = 2L),
        )

        // Publishing or deleting a listing marks catalog dirty -> full reload.
        holder.markCatalogDirty()
        assertEquals(MarketplaceEntryLoadAction.FULL_LOAD, holder.resolveEntryLoadAction(connectionEpoch = 1L))
    }

    @Test
    fun `host switching retains selected host across detail return and isolates per-host caches`() {
        val routeHostState = MarketplaceStateHolder()
        val secondHostState = MarketplaceStateHolder()

        seedLoadedState(routeHostState, connectionEpoch = 1L)
        secondHostState.setSelectedTab(MarketTabKind.Installed)
        secondHostState.saveScrollPosition(MarketTabKind.Installed, index = 7, offset = 88)
        seedLoadedState(secondHostState, connectionEpoch = 3L)

        // User switched capsule from host-a to host-b and opened a detail screen on host-b.
        routeHostState.markNavigatedToChild("host-b")
        val (restoredHostId, returning) = routeHostState.consumeEntryHostId("host-a")
        assertEquals("host-b", restoredHostId)
        assertTrue(returning)

        secondHostState.onEnter(MarketTabKind.Discover, initialFilter = null, isReturningFromChild = returning)
        assertEquals(MarketTabKind.Installed, secondHostState.state.value.selectedTab)
        assertEquals(MarketplaceScrollPosition(7, 88), secondHostState.state.value.installedScroll)
        assertEquals(MarketplaceEntryLoadAction.NONE, secondHostState.resolveEntryLoadAction(connectionEpoch = 3L))

        // Leaving Marketplace completely resets the retained host override for the next fresh entry.
        val (freshHostId, freshReturning) = routeHostState.consumeEntryHostId("host-a")
        assertEquals("host-a", freshHostId)
        assertFalse(freshReturning)
    }

    @Test
    fun `fresh re-entry applies route initialTab and initialFilter while keeping cached catalog`() {
        val holder = MarketplaceStateHolder()
        holder.setSelectedTab(MarketTabKind.Discover)
        holder.setSearchQuery("postgres")
        holder.saveScrollPosition(MarketTabKind.Discover, index = 5, offset = 60)
        seedLoadedState(holder, connectionEpoch = 1L, searchQuery = "postgres")

        // Fresh entry (not returning from a child detail route) targeting Installed + mcp filter.
        holder.onEnter(
            initialTab = MarketTabKind.Installed,
            initialFilter = "mcp",
            isReturningFromChild = false,
        )

        val snap = holder.state.value
        assertEquals(MarketTabKind.Installed, snap.selectedTab)
        assertEquals(InstalledKindFilter.Mcp, snap.installedFilter)
        assertEquals(DiscoverKindFilter.Mcp, snap.discoverFilter)
        assertEquals("", snap.searchQuery)
        assertEquals(MarketplaceScrollPosition(0, 0), snap.discoverScroll)
        assertFalse(snap.loading)
        assertTrue(snap.hasLoadedOnce)
        assertEquals(2, snap.communityItems.size)
        // Changing discoverFilter/searchQuery relative to cached query triggers only a query update.
        assertTrue(holder.shouldFetchDiscoverQuery(snap.searchQuery, snap.discoverFilter))
    }

    @Test
    fun `live connection and tool-change updates mutate retained cache directly`() {
        val holder = MarketplaceStateHolder()
        seedLoadedState(holder)

        holder.applyConnectionChange("srv-1", MarketConnection.Connected())
        assertEquals(MarketConnection.Connected(), holder.state.value.connections["srv-1"])

        val diff = McpToolChanges(serverId = "srv-1", added = listOf("read_file"))
        holder.applyMcpToolChanges("srv-1", diff)
        assertEquals(diff, holder.state.value.mcpToolChanges["srv-1"])

        holder.applyMcpToolChanges("srv-1", null)
        assertNull(holder.state.value.mcpToolChanges["srv-1"])
    }

    @OptIn(ExperimentalCoroutinesApi::class)
    @Test
    fun `loadMoreCommunity sends null kind in search mode and filter kind in browse mode`() = runTest {
        val holder = MarketplaceStateHolder()
        holder.setDiscoverFilter(DiscoverKindFilter.Mcp)
        holder.setSearchQuery("  git  ")
        seedLoadedState(
            holder = holder,
            searchQuery = "  git  ",
            discoverFilter = DiscoverKindFilter.Mcp,
        )

        val recordedCalls = mutableListOf<Triple<String?, String?, String>>()
        val appliedPages = mutableListOf<CommunityDirectory>()

        val searchJob = holder.loadMoreCommunity(
            scope = this,
            hostId = "host-1",
            activeHostId = { "host-1" },
            fetchPage = { query, kind, cursor ->
                recordedCalls += Triple(query, kind, cursor)
                CommunityDirectory(
                    items = listOf(
                        communityItem("skill-2", "PR Reviewer"),
                        communityItem("mcp-3", "Git MCP", kind = "mcp-server"),
                    ),
                    yours = listOf(communityItem("your-1", "My Git Tool", kind = "mcp-server")),
                    next = "cursor-page-3",
                )
            },
            onPageApplied = { appliedPages += it },
        )
        assertNotNull(searchJob)
        advanceUntilIdle()

        assertEquals(listOf(Triple("git", null, "cursor-page-2")), recordedCalls)
        assertEquals(1, appliedPages.size)
        val afterSearchPage = holder.state.value
        assertFalse(afterSearchPage.loadingMoreCommunity)
        assertEquals(listOf("skill-1", "skill-2", "mcp-3"), afterSearchPage.communityItems.map { it.id })
        assertEquals(listOf("your-1"), afterSearchPage.communityYours.map { it.id })
        assertEquals("cursor-page-3", afterSearchPage.communityNext)

        // Browse mode (blank search query) with a specific category filter sends that filter's kind.
        holder.setSearchQuery("   ")
        seedLoadedState(
            holder = holder,
            searchQuery = "   ",
            discoverFilter = DiscoverKindFilter.Mcp,
        )
        val browseJob = holder.loadMoreCommunity(
            scope = this,
            hostId = "host-1",
            activeHostId = { "host-1" },
            fetchPage = { query, kind, cursor ->
                recordedCalls += Triple(query, kind, cursor)
                CommunityDirectory(
                    items = listOf(communityItem("mcp-4", "Postgres MCP", kind = "mcp-server")),
                    next = null,
                )
            },
        )
        assertNotNull(browseJob)
        advanceUntilIdle()

        assertEquals(Triple(null, "mcp-server", "cursor-page-2"), recordedCalls.last())
        assertFalse(holder.state.value.loadingMoreCommunity)
        assertNull(holder.state.value.communityNext)
        assertEquals(listOf("skill-1", "skill-2", "mcp-4"), holder.state.value.communityItems.map { it.id })
    }

    @OptIn(ExperimentalCoroutinesApi::class)
    @Test
    fun `loadMoreCommunity blocks concurrent duplicate triggers until active request completes`() = runTest {
        val holder = MarketplaceStateHolder()
        seedLoadedState(holder)

        val gate = CompletableDeferred<CommunityDirectory>()
        var fetchCount = 0

        val firstJob = holder.loadMoreCommunity(
            scope = this,
            hostId = "host-1",
            activeHostId = { "host-1" },
            fetchPage = { _, _, _ ->
                fetchCount++
                gate.await()
            },
        )
        assertNotNull(firstJob)
        assertTrue(holder.state.value.loadingMoreCommunity)

        // Duplicate clicks before the first request completes must be ignored.
        assertNull(
            holder.loadMoreCommunity(
                scope = this,
                hostId = "host-1",
                activeHostId = { "host-1" },
                fetchPage = { _, _, _ ->
                    fetchCount++
                    CommunityDirectory()
                },
            ),
        )
        assertNull(holder.beginLoadMoreCommunity("host-1"))
        advanceUntilIdle()
        assertEquals(1, fetchCount)

        gate.complete(
            CommunityDirectory(
                items = listOf(communityItem("skill-3", "Lint Fixer")),
                next = "cursor-page-3",
            ),
        )
        advanceUntilIdle()

        assertFalse(holder.state.value.loadingMoreCommunity)
        assertEquals("cursor-page-3", holder.state.value.communityNext)
        assertEquals(listOf("skill-1", "skill-2", "skill-3"), holder.state.value.communityItems.map { it.id })

        // Once completed, the next page can be requested normally.
        val nextRequest = holder.beginLoadMoreCommunity("host-1")
        assertNotNull(nextRequest)
        assertEquals("cursor-page-3", nextRequest!!.cursor)
    }

    @OptIn(ExperimentalCoroutinesApi::class)
    @Test
    fun `switching discover filter cancels in-flight pagination and blocks stale epoch writes`() = runTest {
        val holder = MarketplaceStateHolder()
        holder.setDiscoverFilter(DiscoverKindFilter.Skills)
        seedLoadedState(holder, discoverFilter = DiscoverKindFilter.Skills)

        val gate = CompletableDeferred<CommunityDirectory>()
        var appliedCount = 0
        val inFlightRequestEpoch = holder.state.value.communityQueryEpoch

        val job = holder.loadMoreCommunity(
            scope = this,
            hostId = "host-1",
            activeHostId = { "host-1" },
            fetchPage = { _, _, _ -> gate.await() },
            onPageApplied = { appliedCount++ },
        )
        assertNotNull(job)
        advanceUntilIdle()
        assertTrue(holder.state.value.loadingMoreCommunity)

        // Switching to MCP cancels the in-flight Skills pagination without setting an error.
        holder.setDiscoverFilter(DiscoverKindFilter.Mcp)
        advanceUntilIdle()

        assertTrue(job!!.isCancelled)
        assertFalse(holder.state.value.loadingMoreCommunity)
        assertNull(holder.state.value.error)

        // Before the new MCP primary page arrives, the stale Skills cursor cannot be paged under MCP.
        assertNull(holder.beginLoadMoreCommunity("host-1"))

        val mcpPage1 = CommunityDirectory(
            items = listOf(communityItem("mcp-1", "Linear MCP", kind = "mcp-server")),
            next = "mcp-cursor-2",
        )
        assertTrue(
            holder.applyCommunityPrimaryPage(
                query = MarketplaceCommunityQuery(query = "", kind = "mcp-server"),
                searchQuery = null,
                page = mcpPage1,
            ),
        )

        // Late stale Skills pagination response must not pollute the new MCP list or cursor.
        val staleRequest = MarketplaceCommunityLoadMoreRequest(
            hostId = "host-1",
            query = MarketplaceCommunityQuery(query = "", kind = "skill"),
            cursor = "cursor-page-2",
            epoch = inFlightRequestEpoch,
        )
        val stalePage = CommunityDirectory(
            items = listOf(communityItem("skill-stale", "Stale Skill")),
            yours = listOf(communityItem("your-stale", "Stale Yours")),
            next = "stale-cursor-3",
        )
        assertFalse(holder.completeLoadMoreCommunitySuccess(staleRequest, activeHostId = "host-1", page = stalePage))
        assertEquals(listOf("mcp-1"), holder.state.value.communityItems.map { it.id })
        assertTrue(holder.state.value.communityYours.isEmpty())
        assertEquals("mcp-cursor-2", holder.state.value.communityNext)
        assertEquals(0, appliedCount)

        // Switching back to Skills (ABA) still rejects the superseded epoch.
        holder.setDiscoverFilter(DiscoverKindFilter.Skills)
        assertFalse(holder.completeLoadMoreCommunitySuccess(staleRequest, activeHostId = "host-1", page = stalePage))
        assertEquals(listOf("mcp-1"), holder.state.value.communityItems.map { it.id })
        assertEquals("mcp-cursor-2", holder.state.value.communityNext)
    }

    @OptIn(ExperimentalCoroutinesApi::class)
    @Test
    fun `changing search query cancels in-flight pagination and drops stale responses and errors`() = runTest {
        val holder = MarketplaceStateHolder()
        holder.setDiscoverFilter(DiscoverKindFilter.Skills)
        holder.setSearchQuery("git")
        seedLoadedState(
            holder = holder,
            searchQuery = "git",
            discoverFilter = DiscoverKindFilter.Skills,
        )

        val gate = CompletableDeferred<CommunityDirectory>()
        val staleRequest = MarketplaceCommunityLoadMoreRequest(
            hostId = "host-1",
            query = MarketplaceCommunityQuery(query = "git", kind = null),
            cursor = "cursor-page-2",
            epoch = holder.state.value.communityQueryEpoch,
        )

        var capturedKind: String? = "unexpected"
        val job = holder.loadMoreCommunity(
            scope = this,
            hostId = "host-1",
            activeHostId = { "host-1" },
            fetchPage = { _, kind, _ ->
                capturedKind = kind
                gate.await()
            },
        )
        assertNotNull(job)
        advanceUntilIdle()
        assertNull(capturedKind)

        holder.setSearchQuery("postgres")
        advanceUntilIdle()

        assertTrue(job!!.isCancelled)
        assertFalse(holder.state.value.loadingMoreCommunity)
        assertNull(holder.state.value.error)

        assertTrue(
            holder.applyCommunityPrimaryPage(
                query = MarketplaceCommunityQuery(query = "postgres", kind = null),
                searchQuery = "postgres",
                page = CommunityDirectory(
                    items = listOf(communityItem("pg-1", "Postgres MCP", kind = "mcp-server")),
                    next = "pg-cursor-2",
                ),
            ),
        )

        // Stale primary result for the previous query is ignored too.
        assertFalse(
            holder.applyCommunityPrimaryPage(
                query = MarketplaceCommunityQuery(query = "git", kind = null),
                searchQuery = "git",
                page = CommunityDirectory(items = listOf(communityItem("git-stale", "Stale Git"))),
            ),
        )

        // Late stale page and stale failure from "git" must not affect "postgres".
        assertFalse(
            holder.completeLoadMoreCommunitySuccess(
                request = staleRequest,
                activeHostId = "host-1",
                page = CommunityDirectory(items = listOf(communityItem("git-page-2", "Git Page 2")), next = "git-3"),
            ),
        )
        holder.completeLoadMoreCommunityFailure(
            request = staleRequest,
            activeHostId = "host-1",
            errorMessage = "stale failure",
        )

        val snap = holder.state.value
        assertEquals(listOf("pg-1"), snap.communityItems.map { it.id })
        assertEquals("pg-cursor-2", snap.communityNext)
        assertNull(snap.error)
    }

    @OptIn(ExperimentalCoroutinesApi::class)
    @Test
    fun `host switch cancels pagination and prevents stale page or error from being applied`() = runTest {
        val holder = MarketplaceStateHolder()
        seedLoadedState(holder)

        // Case 1: Active host changes before a pending response arrives.
        var currentHostId = "host-a"
        val gate = CompletableDeferred<CommunityDirectory>()
        var applied = false

        val job1 = holder.loadMoreCommunity(
            scope = this,
            hostId = "host-a",
            activeHostId = { currentHostId },
            fetchPage = { _, _, _ -> gate.await() },
            onPageApplied = { applied = true },
        )
        assertNotNull(job1)
        advanceUntilIdle()
        assertTrue(holder.state.value.loadingMoreCommunity)

        currentHostId = "host-b"
        gate.complete(
            CommunityDirectory(
                items = listOf(communityItem("host-a-page-2", "Host A Page 2")),
                next = "cursor-page-3",
            ),
        )
        advanceUntilIdle()

        assertFalse(applied)
        assertFalse(holder.state.value.loadingMoreCommunity)
        assertEquals(listOf("skill-1", "skill-2"), holder.state.value.communityItems.map { it.id })
        assertEquals("cursor-page-2", holder.state.value.communityNext)
        assertNull(holder.state.value.error)

        // Case 2: Explicit host-switch pagination cancellation cancels the coroutine and advances epoch.
        currentHostId = "host-a"
        val gate2 = CompletableDeferred<CommunityDirectory>()
        val job2 = holder.loadMoreCommunity(
            scope = this,
            hostId = "host-a",
            activeHostId = { currentHostId },
            fetchPage = { _, _, _ -> gate2.await() },
        )
        assertNotNull(job2)
        advanceUntilIdle()

        holder.cancelCommunityPagination()
        advanceUntilIdle()

        assertTrue(job2!!.isCancelled)
        assertFalse(holder.state.value.loadingMoreCommunity)
        assertNull(holder.state.value.error)
    }

    @OptIn(ExperimentalCoroutinesApi::class)
    @Test
    fun `active loadMore failure surfaces error and retains cursor for retry while primary reload cancels in-flight loadMore`() = runTest {
        val holder = MarketplaceStateHolder()
        seedLoadedState(holder)

        val failedJob = holder.loadMoreCommunity(
            scope = this,
            hostId = "host-1",
            activeHostId = { "host-1" },
            fetchPage = { _, _, _ -> throw IllegalStateException("network timeout") },
        )
        assertNotNull(failedJob)
        advanceUntilIdle()

        assertFalse(holder.state.value.loadingMoreCommunity)
        assertNull(holder.state.value.error)
        assertEquals("network timeout", holder.state.value.communityError)
        assertEquals(CommunityFooter.Failed("network timeout"), holder.state.value.communityFooter)
        assertEquals("cursor-page-2", holder.state.value.communityNext)

        // Starting another loadMore and receiving a primary page reload cancels the in-flight job.
        val gate = CompletableDeferred<CommunityDirectory>()
        val retryJob = holder.loadMoreCommunity(
            scope = this,
            hostId = "host-1",
            activeHostId = { "host-1" },
            fetchPage = { _, _, _ -> gate.await() },
        )
        assertNotNull(retryJob)
        advanceUntilIdle()

        assertTrue(
            holder.applyCommunityPrimaryPage(
                query = MarketplaceCommunityQuery(query = "", kind = null),
                searchQuery = null,
                page = CommunityDirectory(
                    items = listOf(communityItem("fresh-1", "Fresh Item")),
                    next = "fresh-cursor-2",
                ),
            ),
        )
        advanceUntilIdle()

        assertTrue(retryJob!!.isCancelled)
        assertFalse(holder.state.value.loadingMoreCommunity)
        assertEquals(listOf("fresh-1"), holder.state.value.communityItems.map { it.id })
        assertEquals("fresh-cursor-2", holder.state.value.communityNext)
    }

    @Test
    fun `a next page the computer could not read shows why and can be asked for again`() = runTest {
        val holder = MarketplaceStateHolder()
        seedLoadedState(holder)
        val before = holder.state.value.communityItems

        holder.loadMoreCommunity(
            scope = this,
            hostId = "host-1",
            activeHostId = { "host-1" },
            fetchPage = { _, _, _ -> CommunityDirectory(error = "Could not reach the Marketplace") },
        )
        advanceUntilIdle()

        assertEquals(CommunityFooter.Failed("Could not reach the Marketplace"), holder.state.value.communityFooter)
        assertEquals(before, holder.state.value.communityItems)
        assertEquals("cursor-page-2", holder.beginLoadMoreCommunity("host-1")?.cursor)
    }

    @Test
    fun `load more reads the category again when its first page did not come`() = runTest {
        val holder = MarketplaceStateHolder()
        seedLoadedState(holder)
        assertEquals(CommunityFooter.More, holder.state.value.communityFooter)
        assertFalse(holder.retryCommunityFirstPage())

        holder.setDiscoverFilter(DiscoverKindFilter.Themes)
        val themes = holder.state.value.desiredCommunityQuery
        assertEquals(CommunityFooter.Loading, holder.state.value.communityFooter)

        assertNull(holder.loadCommunityFirstPage(themes) { _, _ -> throw IllegalStateException("offline") })
        assertEquals(CommunityFooter.Failed("offline"), holder.state.value.communityFooter)
        assertNull(holder.state.value.error)

        val retry = holder.state.value.communityRetry
        assertTrue(holder.retryCommunityFirstPage())
        assertEquals(retry + 1, holder.state.value.communityRetry)
        assertEquals(CommunityFooter.Loading, holder.state.value.communityFooter)
        assertTrue(holder.shouldFetchDiscoverQuery("", DiscoverKindFilter.Themes))

        val theme = communityItem("theme-1", "Dusk", kind = "theme")
        val asked = mutableListOf<Pair<String?, String?>>()
        val page = holder.loadCommunityFirstPage(themes) { query, kind ->
            asked += query to kind
            CommunityDirectory(items = listOf(theme), next = "themes-2")
        }
        assertNotNull(page)
        assertEquals(listOf<Pair<String?, String?>>(null to "theme"), asked)
        assertEquals(listOf(theme), holder.state.value.communityItems)
        assertEquals(CommunityFooter.More, holder.state.value.communityFooter)
        assertEquals("themes-2", holder.beginLoadMoreCommunity("host-1")?.cursor)
    }

    @Test
    fun `a first page that fails after another category was picked says nothing there`() = runTest {
        val holder = MarketplaceStateHolder()
        seedLoadedState(holder)
        holder.setDiscoverFilter(DiscoverKindFilter.Themes)
        val themes = holder.state.value.desiredCommunityQuery
        holder.loadCommunityFirstPage(themes) { _, _ ->
            holder.setDiscoverFilter(DiscoverKindFilter.All)
            throw IllegalStateException("offline")
        }
        assertNull(holder.state.value.communityError)
        assertEquals(CommunityFooter.More, holder.state.value.communityFooter)
    }

    @Test
    fun `a page that times out is a failure to show`() = runTest {
        val holder = MarketplaceStateHolder()
        seedLoadedState(holder)
        holder.loadMoreCommunity(
            scope = this,
            hostId = "host-1",
            activeHostId = { "host-1" },
            fetchPage = { _, _, _ -> withTimeout(10) { awaitCancellation() } },
        )
        advanceUntilIdle()
        assertTrue(holder.state.value.communityFooter is CommunityFooter.Failed)
    }
}
