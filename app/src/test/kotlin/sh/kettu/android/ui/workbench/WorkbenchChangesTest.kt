package cn.sparkon.tutti.ui.workbench

import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.LifecycleOwner
import androidx.lifecycle.LifecycleRegistry
import androidx.lifecycle.compose.LocalLifecycleOwner
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.ExperimentalCoroutinesApi
import kotlinx.coroutines.test.UnconfinedTestDispatcher
import kotlinx.coroutines.test.resetMain
import kotlinx.coroutines.test.runTest
import kotlinx.coroutines.test.setMain
import kotlinx.serialization.json.JsonNull
import kotlinx.serialization.json.encodeToJsonElement
import org.junit.jupiter.api.AfterEach
import org.junit.jupiter.api.Assertions.assertEquals
import org.junit.jupiter.api.Assertions.assertNull
import org.junit.jupiter.api.BeforeEach
import org.junit.jupiter.api.Test
import cn.sparkon.tutti.app.HostModel
import cn.sparkon.tutti.app.KettuStrings
import cn.sparkon.tutti.testing.withComposition
import sh.kettu.kit.client.FixtureChannel
import sh.kettu.kit.core.HostRpcException
import sh.kettu.kit.core.KettuJson
import sh.kettu.kit.model.ChangeStatus
import sh.kettu.kit.model.ChangedFile
import sh.kettu.kit.model.GitStatus
import sh.kettu.kit.remote.ChannelMessage
import sh.kettu.kit.remote.ConnectionState
import sh.kettu.kit.remote.KnownHost

/** The Workbench says how many files changed, reads it again on return, and says nothing until it knows. */
@OptIn(ExperimentalCoroutinesApi::class)
class WorkbenchChangesTest {

    private class Owner : LifecycleOwner {
        override val lifecycle = LifecycleRegistry.createUnsafe(this)
    }

    private val owner = Owner().apply { lifecycle.currentState = Lifecycle.State.RESUMED }
    private lateinit var prevLocale: String

    private var repository = true
    private var reply: suspend () -> Int = { 0 }

    private val channel = FixtureChannel()
        .handle("git.status") {
            val root = GitStatus.Repository(root = PROJECT, gitDir = "$PROJECT/.git").takeIf { repository }
            KettuJson.encodeToJsonElement(
                GitStatus(projectPath = PROJECT, repo = root, head = GitStatus.Head(branch = "main")),
            )
        }
        .handle("git.changes") {
            KettuJson.encodeToJsonElement(
                List(reply()) { ChangedFile(path = "file-$it", status = ChangeStatus.MODIFIED) },
            )
        }
        .handle("git.unwatch") { JsonNull }

    private val host = HostModel(
        knownHost = KnownHost(name = "Computer", publicKey = ByteArray(32) { 7 }),
        channel = channel,
        deviceCache = null,
        dispatcher = Dispatchers.Unconfined,
    )

    @BeforeEach
    fun setUp() {
        prevLocale = KettuStrings.currentLocale
        KettuStrings.currentLocale = "en"
        Dispatchers.setMain(UnconfinedTestDispatcher())
        host.handleChannelMessage(ChannelMessage.State(ConnectionState.Connecting))
    }

    @AfterEach
    fun tearDown() {
        host.stop()
        Dispatchers.resetMain()
        KettuStrings.currentLocale = prevLocale
    }

    private fun become(state: ConnectionState) = host.handleChannelMessage(ChannelMessage.State(state))

    private fun reads() = channel.recorded.count { it.method == "git.changes" }

    /** [block] gets a function that recomposes and returns the tile's text, null while it is out of view. */
    private fun check(block: suspend (show: (Boolean) -> String?) -> Unit) = runTest {
        var inView by mutableStateOf(true)
        var text: String? = null
        withComposition(
            content = {
                CompositionLocalProvider(LocalLifecycleOwner provides owner) {
                    text = if (inView) changesTileText(rememberChangedFilesCount(host, PROJECT)) else null
                }
            },
        ) { pumpFrame ->
            block { show ->
                inView = show
                repeat(3) { pumpFrame() }
                text
            }
        }
    }

    @Test
    fun `the tile is empty until the number is known`() {
        val answer = CompletableDeferred<Int>()
        reply = { answer.await() }
        check { show ->
            assertEquals("", show(true))
            become(ConnectionState.Online)
            assertEquals("", show(true))
            answer.complete(3)
            assertEquals("3 files", show(true))
            assertEquals(1, reads())
        }
    }

    @Test
    fun `coming back to the Workbench or to the app reads again`() {
        var changed = 2
        reply = { changed }
        become(ConnectionState.Online)
        check { show ->
            assertEquals("2 files", show(true))

            assertNull(show(false))
            changed = 5
            assertEquals("5 files", show(true))

            owner.lifecycle.currentState = Lifecycle.State.STARTED
            changed = 0
            assertEquals("5 files", show(true))
            owner.lifecycle.currentState = Lifecycle.State.RESUMED
            assertEquals("Clean", show(true))
        }
    }

    @Test
    fun `a failed read and a folder without Git do not say Clean`() {
        reply = { throw HostRpcException("internal", "no answer") }
        become(ConnectionState.Online)
        check { show ->
            assertEquals("", show(true))
            assertNull(show(false))
            repository = false
            assertEquals("", show(true))
        }
    }

    private companion object {
        const val PROJECT = "/work/app"
    }
}
