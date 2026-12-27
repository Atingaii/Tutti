package cn.sparkon.tutti.app

import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.flow.Flow
import kotlinx.coroutines.flow.MutableSharedFlow
import kotlinx.coroutines.launch
import kotlinx.coroutines.runBlocking
import kotlinx.serialization.json.JsonElement
import kotlinx.serialization.json.JsonObject
import org.junit.jupiter.api.Assertions.assertEquals
import org.junit.jupiter.api.Assertions.assertFalse
import org.junit.jupiter.api.Assertions.assertNotNull
import org.junit.jupiter.api.Assertions.assertNull
import org.junit.jupiter.api.Assertions.assertTrue
import org.junit.jupiter.api.Test
import sh.kettu.kit.core.HostChannel
import sh.kettu.kit.core.HostEvent
import sh.kettu.kit.model.TerminalInfo
import sh.kettu.kit.remote.ChannelMessage
import sh.kettu.kit.remote.KnownHost
import sh.kettu.kit.terminal.TerminalSurfaceTracker

class TerminalsRestartedHostModelTest {

    private class StubHostChannel : HostChannel {
        private val _events = MutableSharedFlow<HostEvent>(replay = 0, extraBufferCapacity = 16)
        override val events: Flow<HostEvent> = _events

        override suspend fun request(method: String, params: JsonObject): JsonElement? = null
    }

    private fun testKnownHost() = KnownHost(
        name = "Studio",
        publicKey = ByteArray(32) { 0x42 },
    )

    @Test
    fun `HostModel consumes TerminalsRestarted and resets active terminal surface state for re-attach`() = runBlocking {
        val host = HostModel(
            knownHost = testKnownHost(),
            channel = StubHostChannel(),
            deviceCache = null,
            dispatcher = Dispatchers.Unconfined,
        )
        val tracker = TerminalSurfaceTracker()
        val t1 = TerminalInfo(id = "term-1", projectPath = "/work", shell = "zsh", createdAt = 1.0)
        val t2 = TerminalInfo(id = "term-2", projectPath = "/work", shell = "zsh", createdAt = 2.0)
        tracker.tabs.listed(listOf(t1, t2))

        val c1 = tracker.coordinatorOf("term-1")
        val c2 = tracker.coordinatorOf("term-2")
        c1.completeAttach(requireNotNull(c1.tryBeginAttach()), "\u001B[1;1HOutput-1")
        c2.completeAttach(requireNotNull(c2.tryBeginAttach()), "\u001B[1;1HOutput-2")
        assertTrue(c1.isReplayed)
        assertTrue(c2.isReplayed)
        assertNull(c2.tryBeginAttach())

        val received = mutableListOf<List<String>>()
        val collectJob = launch(Dispatchers.Unconfined) {
            host.terminalsRestarted.collect { ids ->
                received += ids
                tracker.onTerminalsRestarted(ids)
            }
        }
        try {
            host.handleChannelMessage(ChannelMessage.TerminalsRestarted(listOf("term-1")))
            host.handleChannelMessage(ChannelMessage.TerminalsRestarted(emptyList()))

            assertEquals(listOf(listOf("term-1"), emptyList()), received)
            assertEquals(setOf("term-1"), tracker.tabs.stale)
            assertTrue(tracker.portEnded)
            assertFalse(c1.isReplayed)
            assertFalse(c2.isReplayed)
            // Previously rendered screen output stays visible while stale / awaiting re-attach.
            assertEquals("Output-1", c1.emulator.plainLines()[0])
            assertEquals("Output-2", c2.emulator.plainLines()[0])
            // Non-stale terminal can re-attach on next use instead of being blocked by replayed=true.
            assertNotNull(c2.tryBeginAttach())
        } finally {
            collectJob.cancel()
            host.stop()
        }
    }
}
