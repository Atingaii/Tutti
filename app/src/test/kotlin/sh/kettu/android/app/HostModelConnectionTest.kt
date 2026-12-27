package cn.sparkon.tutti.app

import kotlinx.coroutines.ExperimentalCoroutinesApi
import kotlinx.coroutines.flow.first
import kotlinx.coroutines.runBlocking
import kotlinx.coroutines.test.StandardTestDispatcher
import kotlinx.coroutines.test.TestCoroutineScheduler
import kotlinx.coroutines.withTimeout
import org.junit.jupiter.api.Assertions.assertEquals
import org.junit.jupiter.api.Test
import cn.sparkon.tutti.ui.common.HostLinkVisual
import sh.kettu.kit.remote.ClientInfo
import sh.kettu.kit.remote.ConnectionState
import sh.kettu.kit.remote.DirectAddress
import sh.kettu.kit.remote.KnownHost
import sh.kettu.kit.remote.NoiseKeyPair
import sh.kettu.kit.remote.RemoteChannel
import java.io.IOException

@OptIn(ExperimentalCoroutinesApi::class)
class HostModelConnectionTest {

    /** A computer on the same network answers before the main thread gets to what the model queued. */
    @Test
    fun `shows a connection that settled before the model's coroutines ran`() = runBlocking {
        // Runs nothing until told to, like a main thread that is busy.
        val mainThread = TestCoroutineScheduler()
        val deviceKey = NoiseKeyPair.generate()
        val known = KnownHost(
            name = "Desk",
            publicKey = NoiseKeyPair.generate().publicKey,
            addresses = listOf(DirectAddress("192.0.2.1", 42420)),
        )
        val remote = RemoteChannel(
            host = known,
            client = ClientInfo(version = "0.0.39"),
            deviceKey = { deviceKey },
            timing = RemoteChannel.Timing(attemptMs = 200L, backoffMs = 60_000L, maxBackoffMs = 60_000L),
            connect = { throw IOException("refused") },
        )
        val host = HostModel(known, remote, null, null, dispatcher = StandardTestDispatcher(mainThread))
        try {
            remote.start()
            withTimeout(5_000) { remote.connectionState.first { it !is ConnectionState.Connecting } }
            mainThread.runCurrent()
            assertEquals(HostLinkVisual.Reconnecting, host.state.value.linkVisual)
        } finally {
            host.stop()
        }
    }
}
