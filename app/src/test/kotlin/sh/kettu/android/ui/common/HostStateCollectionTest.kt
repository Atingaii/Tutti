package cn.sparkon.tutti.ui.common

import androidx.compose.runtime.AbstractApplier
import androidx.compose.runtime.BroadcastFrameClock
import androidx.compose.runtime.Composable
import androidx.compose.runtime.Composition
import androidx.compose.runtime.Recomposer
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.runtime.snapshots.Snapshot
import kotlinx.coroutines.CoroutineStart
import kotlinx.coroutines.ExperimentalForInheritanceCoroutinesApi
import kotlinx.coroutines.cancelAndJoin
import kotlinx.coroutines.flow.FlowCollector
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.launch
import kotlinx.coroutines.test.TestScope
import kotlinx.coroutines.test.runTest
import org.junit.jupiter.api.Assertions.assertEquals
import org.junit.jupiter.api.Assertions.assertTrue
import org.junit.jupiter.api.Test
import cn.sparkon.tutti.app.HostUiState

class HostStateCollectionTest {

    private class NoOpApplier : AbstractApplier<Unit>(Unit) {
        override fun insertTopDown(index: Int, instance: Unit) = Unit
        override fun insertBottomUp(index: Int, instance: Unit) = Unit
        override fun remove(index: Int, count: Int) = Unit
        override fun move(from: Int, to: Int, count: Int) = Unit
        override fun onClear() = Unit
    }

    private class TrackingHost(
        val id: String,
        initialState: HostUiState,
    ) {
        private val mutable = MutableStateFlow(initialState)
        var collectStarts: Int = 0
            private set
        var activeCollectors: Int = 0
            private set

        @OptIn(ExperimentalForInheritanceCoroutinesApi::class)
        val state: StateFlow<HostUiState> = object : StateFlow<HostUiState> {
            override val replayCache: List<HostUiState> get() = mutable.replayCache
            override val value: HostUiState get() = mutable.value
            override suspend fun collect(collector: FlowCollector<HostUiState>): Nothing {
                collectStarts++
                activeCollectors++
                try {
                    mutable.collect(collector)
                } finally {
                    activeCollectors--
                }
            }
        }

        fun emit(newState: HostUiState) {
            mutable.value = newState
        }
    }

    private fun hostState(
        id: String,
        name: String,
        linkVisual: HostLinkVisual,
    ): HostUiState = HostUiState(
        id = id,
        name = name,
        linkVisual = linkVisual,
    )

    private suspend fun TestScope.withComposition(
        content: @Composable () -> Unit,
        block: suspend (pumpFrame: () -> Unit) -> Unit,
    ) {
        val frameClock = BroadcastFrameClock()
        val recomposer = Recomposer(coroutineContext + frameClock)
        val recomposeJob = launch(frameClock, start = CoroutineStart.UNDISPATCHED) {
            recomposer.runRecomposeAndApplyChanges()
        }
        val composition = Composition(NoOpApplier(), recomposer)
        var frameNanos = 0L
        val pumpFrame: () -> Unit = {
            testScheduler.runCurrent()
            Snapshot.sendApplyNotifications()
            testScheduler.runCurrent()
            frameNanos += 16_000_000L
            frameClock.sendFrame(frameNanos)
            testScheduler.runCurrent()
        }
        try {
            composition.setContent(content)
            pumpFrame()
            block(pumpFrame)
        } finally {
            composition.dispose()
            recomposer.cancel()
            recomposeJob.cancelAndJoin()
        }
    }

    @Test
    fun `removing leading host preserves remaining host state and subscription slot on the same frame`() = runTest {
        val hostA = TrackingHost("a", hostState("a", "Mac A", HostLinkVisual.Online))
        val hostB = TrackingHost("b", hostState("b", "Mac B", HostLinkVisual.Offline))
        var hosts by mutableStateOf(listOf(hostA, hostB))
        val observedFrames = mutableListOf<List<Pair<String, HostUiState>>>()

        withComposition(
            content = {
                val pairs = collectKeyedStates(
                    items = hosts,
                    keyOf = TrackingHost::id,
                    stateFlowOf = TrackingHost::state,
                )
                observedFrames += pairs.map { (host, st) -> host.id to st }
            },
        ) { pumpFrame ->
            assertEquals(
                listOf("a" to HostLinkVisual.Online, "b" to HostLinkVisual.Offline),
                observedFrames.last().map { it.first to it.second.linkVisual },
            )
            assertEquals(1, hostA.collectStarts)
            assertEquals(1, hostA.activeCollectors)
            assertEquals(1, hostB.collectStarts)
            assertEquals(1, hostB.activeCollectors)

            observedFrames.clear()
            hosts = listOf(hostB)
            pumpFrame()

            assertTrue(observedFrames.isNotEmpty(), "Expected recomposition after host removal")
            for (frame in observedFrames) {
                assertEquals(listOf("b"), frame.map { it.first })
                assertEquals(listOf("b"), frame.map { it.second.id })
                assertEquals(listOf("Mac B"), frame.map { it.second.name })
                assertEquals(listOf(HostLinkVisual.Offline), frame.map { it.second.linkVisual })
            }
            assertEquals(0, hostA.activeCollectors)
            assertEquals(1, hostB.collectStarts)
            assertEquals(1, hostB.activeCollectors)

            hostB.emit(hostState("b", "Mac B", HostLinkVisual.Online))
            pumpFrame()

            assertEquals(
                listOf("b" to HostLinkVisual.Online),
                observedFrames.last().map { it.first to it.second.linkVisual },
            )
            assertEquals(1, hostB.collectStarts)
        }
    }

    @Test
    fun `prepending and reordering hosts never mismatches states or restarts subscriptions`() = runTest {
        val hostA = TrackingHost("a", hostState("a", "Mac A", HostLinkVisual.Offline))
        val hostB = TrackingHost("b", hostState("b", "Mac B", HostLinkVisual.Online))
        val hostC = TrackingHost("c", hostState("c", "Mac C", HostLinkVisual.Reconnecting))
        var hosts by mutableStateOf(listOf(hostA, hostB))
        val observedFrames = mutableListOf<List<Pair<String, HostUiState>>>()

        withComposition(
            content = {
                val pairs = collectKeyedStates(
                    items = hosts,
                    keyOf = TrackingHost::id,
                    stateFlowOf = TrackingHost::state,
                )
                observedFrames += pairs.map { (host, st) -> host.id to st }
            },
        ) { pumpFrame ->
            observedFrames.clear()
            hosts = listOf(hostC, hostA, hostB)
            pumpFrame()

            assertTrue(observedFrames.isNotEmpty())
            for (frame in observedFrames) {
                assertEquals(listOf("c", "a", "b"), frame.map { it.first })
                assertEquals(listOf("c", "a", "b"), frame.map { it.second.id })
                assertEquals(
                    listOf(HostLinkVisual.Reconnecting, HostLinkVisual.Offline, HostLinkVisual.Online),
                    frame.map { it.second.linkVisual },
                )
            }
            assertEquals(1, hostA.collectStarts)
            assertEquals(1, hostB.collectStarts)
            assertEquals(1, hostC.collectStarts)

            observedFrames.clear()
            hosts = listOf(hostB, hostC, hostA)
            pumpFrame()

            assertTrue(observedFrames.isNotEmpty())
            for (frame in observedFrames) {
                assertEquals(listOf("b", "c", "a"), frame.map { it.first })
                assertEquals(listOf("b", "c", "a"), frame.map { it.second.id })
                assertEquals(
                    listOf(HostLinkVisual.Online, HostLinkVisual.Reconnecting, HostLinkVisual.Offline),
                    frame.map { it.second.linkVisual },
                )
            }
            assertEquals(1, hostA.collectStarts)
            assertEquals(1, hostB.collectStarts)
            assertEquals(1, hostC.collectStarts)
            assertEquals(1, hostA.activeCollectors)
            assertEquals(1, hostB.activeCollectors)
            assertEquals(1, hostC.activeCollectors)
        }
    }

    @Test
    fun `replacing host instance with same id resets slot cleanly without leaking previous state`() = runTest {
        val hostA1 = TrackingHost("a", hostState("a", "Old Mac A", HostLinkVisual.Online))
        val hostA2 = TrackingHost("a", hostState("a", "New Mac A", HostLinkVisual.Offline))
        val hostB = TrackingHost("b", hostState("b", "Mac B", HostLinkVisual.Online))
        var hosts by mutableStateOf(listOf(hostA1, hostB))
        val observedFrames = mutableListOf<List<Pair<String, HostUiState>>>()

        withComposition(
            content = {
                val pairs = collectKeyedStates(
                    items = hosts,
                    keyOf = TrackingHost::id,
                    stateFlowOf = TrackingHost::state,
                )
                observedFrames += pairs.map { (host, st) -> host.id to st }
            },
        ) { pumpFrame ->
            observedFrames.clear()
            hosts = listOf(hostA2, hostB)
            pumpFrame()

            assertTrue(observedFrames.isNotEmpty())
            for (frame in observedFrames) {
                assertEquals(listOf("New Mac A", "Mac B"), frame.map { it.second.name })
                assertEquals(
                    listOf(HostLinkVisual.Offline, HostLinkVisual.Online),
                    frame.map { it.second.linkVisual },
                )
            }
            assertEquals(0, hostA1.activeCollectors)
            assertEquals(1, hostA2.collectStarts)
            assertEquals(1, hostA2.activeCollectors)
            assertEquals(1, hostB.collectStarts)
            assertEquals(1, hostB.activeCollectors)
        }
    }

    @Test
    fun `filtering other online hosts after keyed collection avoids short-circuit slot shifts`() = runTest {
        val hostA = TrackingHost("a", hostState("a", "Mac A", HostLinkVisual.Online))
        val hostB = TrackingHost("b", hostState("b", "Mac B", HostLinkVisual.Online))
        val hostC = TrackingHost("c", hostState("c", "Mac C", HostLinkVisual.Offline))
        var hosts by mutableStateOf(listOf(hostA, hostB, hostC))
        var currentHostId by mutableStateOf("a")
        val observedOtherOnline = mutableListOf<List<Pair<String, String>>>()

        withComposition(
            content = {
                val allHostPairs = collectKeyedStates(
                    items = hosts,
                    keyOf = TrackingHost::id,
                    stateFlowOf = TrackingHost::state,
                )
                val otherOnlineHosts = remember(allHostPairs, currentHostId) {
                    filterEffectiveOnlineHosts(
                        hostStates = allHostPairs,
                        hostIdOf = TrackingHost::id,
                        excludeHostId = currentHostId,
                    )
                }
                observedOtherOnline += otherOnlineHosts.map { (host, st) -> host.id to st.name }
            },
        ) { pumpFrame ->
            assertEquals(listOf("b" to "Mac B"), observedOtherOnline.last())

            // Reorder hosts and switch currentHostId in the same frame.
            observedOtherOnline.clear()
            hosts = listOf(hostC, hostB, hostA)
            currentHostId = "b"
            pumpFrame()

            assertTrue(observedOtherOnline.isNotEmpty())
            for (frame in observedOtherOnline) {
                assertEquals(listOf("a" to "Mac A"), frame)
            }
            assertEquals(1, hostA.collectStarts)
            assertEquals(1, hostB.collectStarts)
            assertEquals(1, hostC.collectStarts)

            // Flip online states: hostA goes offline, hostC comes online.
            hostA.emit(hostState("a", "Mac A", HostLinkVisual.Offline))
            hostC.emit(hostState("c", "Mac C", HostLinkVisual.Online))
            pumpFrame()

            assertEquals(listOf("c" to "Mac C"), observedOtherOnline.last())

            // Remove hostC while hostB remains current.
            observedOtherOnline.clear()
            hosts = listOf(hostB, hostA)
            pumpFrame()

            assertTrue(observedOtherOnline.isNotEmpty())
            for (frame in observedOtherOnline) {
                assertEquals(emptyList<Pair<String, String>>(), frame)
            }
            assertEquals(0, hostC.activeCollectors)
            assertEquals(1, hostA.collectStarts)
            assertEquals(1, hostB.collectStarts)
        }
    }

    @Test
    fun `filterEffectiveOnlineHosts handles online, offline, reconnecting, and excluded hosts`() {
        val entries = listOf(
            "a" to hostState("a", "Mac A", HostLinkVisual.Online),
            "b" to hostState("b", "Mac B", HostLinkVisual.Offline),
            "c" to hostState("c", "Mac C", HostLinkVisual.Reconnecting),
            "d" to hostState("d", "Mac D", HostLinkVisual.Online),
        )

        val allOnline = filterEffectiveOnlineHosts(
            hostStates = entries,
            hostIdOf = { it },
        )
        assertEquals(listOf("a", "d"), allOnline.map { it.first })

        val excludingA = filterEffectiveOnlineHosts(
            hostStates = entries,
            hostIdOf = { it },
            excludeHostId = "a",
        )
        assertEquals(listOf("d"), excludingA.map { it.first })
    }

    @Test
    fun `empty host list transitions cleanly to populated and back to empty`() = runTest {
        val hostA = TrackingHost("a", hostState("a", "Mac A", HostLinkVisual.Online))
        var hosts by mutableStateOf<List<TrackingHost>>(emptyList())
        val observedFrames = mutableListOf<List<Pair<String, HostUiState>>>()

        withComposition(
            content = {
                val pairs = collectKeyedStates(
                    items = hosts,
                    keyOf = TrackingHost::id,
                    stateFlowOf = TrackingHost::state,
                )
                observedFrames += pairs.map { (host, st) -> host.id to st }
            },
        ) { pumpFrame ->
            assertEquals(emptyList<Pair<String, HostUiState>>(), observedFrames.last())

            hosts = listOf(hostA)
            pumpFrame()
            assertEquals(listOf("a"), observedFrames.last().map { it.first })
            assertEquals(1, hostA.collectStarts)
            assertEquals(1, hostA.activeCollectors)

            hosts = emptyList()
            pumpFrame()
            assertEquals(emptyList<Pair<String, HostUiState>>(), observedFrames.last())
            assertEquals(0, hostA.activeCollectors)
        }
    }
}
