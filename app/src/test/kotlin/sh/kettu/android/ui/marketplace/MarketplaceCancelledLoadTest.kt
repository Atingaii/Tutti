package cn.sparkon.tutti.ui.marketplace

import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.awaitCancellation
import kotlinx.coroutines.cancelAndJoin
import kotlinx.coroutines.launch
import kotlinx.coroutines.test.runTest
import kotlinx.coroutines.withTimeout
import org.junit.jupiter.api.AfterEach
import org.junit.jupiter.api.Assertions.assertEquals
import org.junit.jupiter.api.Assertions.assertFalse
import org.junit.jupiter.api.Assertions.assertNotNull
import org.junit.jupiter.api.Assertions.assertNull
import org.junit.jupiter.api.Assertions.assertTrue
import org.junit.jupiter.api.Test
import cn.sparkon.tutti.app.HostModel
import cn.sparkon.tutti.app.runCatchingActive
import sh.kettu.kit.client.FixtureChannel
import sh.kettu.kit.remote.KnownHost

/** Leaving Marketplace while it loads stores nothing, so the next visit loads it. */
class MarketplaceCancelledLoadTest {

    private var pausedMethod: String? = null
    private var reached = CompletableDeferred<Unit>()
    private val channel = FixtureChannel(
        fallback = { method, _ ->
            if (method == pausedMethod) {
                reached.complete(Unit)
                awaitCancellation()
            }
            null
        },
    )
    private val host = HostModel(
        knownHost = KnownHost(name = "Studio", publicKey = ByteArray(32) { 3 }),
        channel = channel,
        deviceCache = null,
        dispatcher = Dispatchers.Unconfined,
    )

    @AfterEach
    fun tearDown() = host.stop()

    @Test
    fun `a load cancelled at any request does not count as loaded`() = runTest {
        for (method in listOf("market.connections", "market.catalog", "market.published")) {
            val holder = MarketplaceStateHolder()
            reached = CompletableDeferred()
            pausedMethod = method
            val load = launch { holder.loadAll(host, refreshRemote = false) {} }
            reached.await()
            load.cancelAndJoin()

            assertFalse(holder.state.value.hasLoadedOnce, method)
            assertNull(holder.state.value.error, method)
            assertEquals(MarketplaceEntryLoadAction.FULL_LOAD, holder.resolveEntryLoadAction(connectionEpoch = 0L))

            pausedMethod = null
            holder.loadAll(host, refreshRemote = false) {}
            assertTrue(holder.state.value.hasLoadedOnce, method)
        }
    }

    @Test
    fun `a cancelled refresh keeps the catalog and stops refreshing`() = runTest {
        val holder = MarketplaceStateHolder()
        holder.update { it.copy(hasLoadedOnce = true, loading = false, installedDirty = true) }
        val before = holder.state.value
        pausedMethod = "market.catalog"
        val load = launch { holder.loadAll(host, refreshRemote = true) {} }
        reached.await()
        assertTrue(holder.state.value.refreshing)
        load.cancelAndJoin()

        val after = holder.state.value
        assertFalse(after.refreshing)
        assertEquals(before.catalog, after.catalog)
        assertTrue(after.installedDirty)
    }

    @Test
    fun `a load without the community page does not pass the old list off as the new category`() = runTest {
        val holder = MarketplaceStateHolder()
        val all = holder.state.value.desiredCommunityQuery
        holder.update {
            it.copy(
                hasLoadedOnce = true,
                loading = false,
                lastFetchedCommunityQuery = all,
                communityNext = "all-2",
                discoverFilter = DiscoverKindFilter.Themes,
            )
        }
        holder.loadAll(host, refreshRemote = true) {}

        assertTrue(holder.state.value.communityFirstPageMissing)
        assertTrue(holder.state.value.communityFooter is CommunityFooter.Failed)
        assertNull(holder.beginLoadMoreCommunity(host.id))
    }

    @Test
    fun `leaving during an action is not shown as its failure`() {
        val holder = MarketplaceStateHolder()
        holder.showFailure(CancellationException("left"), "Could not install skill")
        assertNull(holder.state.value.error)
        holder.showFailure(IllegalStateException("refused"))
        assertEquals("refused", holder.state.value.error)
    }

    @Test
    fun `runCatchingActive stops a cancelled caller and keeps a timeout as a failure`() = runTest {
        var wentOn = false
        val started = CompletableDeferred<Unit>()
        val load = launch {
            runCatchingActive {
                started.complete(Unit)
                awaitCancellation()
            }
            wentOn = true
        }
        started.await()
        load.cancelAndJoin()
        assertFalse(wentOn)

        val timedOut = runCatchingActive { withTimeout(10) { awaitCancellation() } }
        assertNotNull(timedOut.exceptionOrNull())
    }
}
