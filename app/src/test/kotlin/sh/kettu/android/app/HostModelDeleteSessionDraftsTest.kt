package cn.sparkon.tutti.app

import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.runBlocking
import kotlinx.serialization.json.JsonNull
import kotlinx.serialization.json.buildJsonArray
import kotlinx.serialization.json.buildJsonObject
import kotlinx.serialization.json.encodeToJsonElement
import kotlinx.serialization.json.put
import org.junit.jupiter.api.AfterEach
import org.junit.jupiter.api.Assertions.assertEquals
import org.junit.jupiter.api.Assertions.assertFalse
import org.junit.jupiter.api.Assertions.assertNotEquals
import org.junit.jupiter.api.Assertions.assertNotNull
import org.junit.jupiter.api.Assertions.assertNull
import org.junit.jupiter.api.Assertions.assertTrue
import org.junit.jupiter.api.BeforeEach
import org.junit.jupiter.api.Test
import org.junit.jupiter.api.io.TempDir
import sh.kettu.kit.client.FixtureChannel
import sh.kettu.kit.core.HostRpcException
import sh.kettu.kit.core.KettuJson
import sh.kettu.kit.model.DraftStore
import sh.kettu.kit.model.SessionOrigin
import sh.kettu.kit.model.SessionStatus
import sh.kettu.kit.model.SessionSummary
import sh.kettu.kit.model.UnsentMessage
import sh.kettu.kit.model.UserContent
import sh.kettu.kit.remote.KnownHost
import java.io.File

class HostModelDeleteSessionDraftsTest {

    private lateinit var prevLocale: String

    @BeforeEach
    fun setUp() {
        prevLocale = KettuStrings.currentLocale
        KettuStrings.currentLocale = "en"
    }

    @AfterEach
    fun tearDown() {
        KettuStrings.currentLocale = prevLocale
    }

    private fun sampleHost(
        channel: FixtureChannel,
        drafts: DraftStore,
    ): HostModel = HostModel(
        knownHost = KnownHost(
            name = "WorkPC",
            publicKey = ByteArray(32) { 21 },
        ),
        channel = channel,
        deviceCache = null,
        dispatcher = Dispatchers.Unconfined,
        drafts = drafts,
    )

    private fun sampleSummary(
        id: String,
        parentId: String? = null,
        origin: SessionOrigin = SessionOrigin.USER,
    ): SessionSummary = SessionSummary(
        id = id,
        agentId = "claude-code",
        projectPath = "/work/demo",
        title = "Session $id",
        status = SessionStatus.READY,
        parentId = parentId,
        origin = origin,
        createdAt = 1_000.0,
        updatedAt = 1_000.0,
    )

    private fun channelWithSessions(
        sessions: List<SessionSummary>,
        onDelete: suspend () -> Unit = {},
    ): FixtureChannel = FixtureChannel()
        .handle("sessions.list") { KettuJson.encodeToJsonElement(sessions) }
        .handle("projects.list") { buildJsonArray {} }
        .handle("projects.noProject") { JsonNull }
        .handle("agents.list") { buildJsonArray {} }
        .handle("agents.options") { buildJsonArray {} }
        .handle("tasks.list") { buildJsonArray {} }
        .handle("bots.list") { buildJsonArray {} }
        .handle("providers.list") { buildJsonArray {} }
        .handle("agentProviders.listAll") { buildJsonObject {} }
        .handle("sessions.delete") {
            onDelete()
            JsonNull
        }

    private fun unsentText(id: String, text: String, createdAt: Long = 100L): UnsentMessage =
        UnsentMessage(
            id = id,
            text = text,
            content = listOf(UserContent.Text(text)),
            createdAt = createdAt,
        )

    private fun seedSessionTree(): List<SessionSummary> = listOf(
        sampleSummary("parent"),
        sampleSummary("child", parentId = "parent"),
        sampleSummary("grandchild", parentId = "child"),
        sampleSummary("other"),
    )

    @Test
    fun `deleteSession preserves parent and sub-session drafts on disk and in SessionModel when RPC fails`(
        @TempDir tempDir: File,
    ) = runBlocking {
        val deleteGate = CompletableDeferred<Unit>()
        val channel = channelWithSessions(
            sessions = seedSessionTree(),
            onDelete = { deleteGate.await() },
        )
        val drafts = DraftStore(tempDir, delayMillis = 0L)
        val host = sampleHost(channel, drafts)
        try {
            host.refreshAll()

            val parentModel = host.sessionModel("parent")
            parentModel.updateDraft("unsent parent draft")
            parentModel.addAnnotation(quote = "quoted line", note = "follow up")
            parentModel.adoptPreSessionDraft(
                text = "",
                attachments = emptyList(),
                unsent = listOf(unsentText("u-parent", "queued parent message")),
            )

            val childModel = host.sessionModel("child")
            childModel.updateDraft("unsent child draft")

            val grandchildModel = host.sessionModel("grandchild")
            grandchildModel.updateDraft("unsent grandchild draft")

            val otherModel = host.sessionModel("other")
            otherModel.updateDraft("unrelated session draft")

            drafts.flushNow()

            // Trigger immediate optimistic delete while RPC remains in flight.
            host.deleteSession("parent")

            assertEquals(setOf("other"), host.state.value.sessions.map { it.id }.toSet())
            assertFalse(parentModel.isScopeActive)
            assertFalse(childModel.isScopeActive)
            assertFalse(grandchildModel.isScopeActive)
            assertTrue(otherModel.isScopeActive)

            // Drafts must NOT be wiped before the host confirms deletion.
            drafts.flushNow()
            val duringFlightStore = DraftStore(tempDir, delayMillis = 0L)
            assertEquals("unsent parent draft", duringFlightStore.read(host.id, "parent")?.text)
            assertEquals(listOf("u-parent"), duringFlightStore.read(host.id, "parent")?.unsent?.map { it.id })
            assertEquals("unsent child draft", duringFlightStore.read(host.id, "child")?.text)
            assertEquals("unsent grandchild draft", duringFlightStore.read(host.id, "grandchild")?.text)
            assertEquals("unrelated session draft", duringFlightStore.read(host.id, "other")?.text)

            // Fail sessions.delete and verify rollback restores summaries and keeps every draft intact.
            deleteGate.completeExceptionally(HostRpcException("offline", "Computer is offline"))
            drafts.flushNow()

            assertEquals(
                setOf("parent", "child", "grandchild", "other"),
                host.state.value.sessions.map { it.id }.toSet(),
            )
            assertEquals("Computer is offline", host.state.value.actionError)

            val afterRollbackStore = DraftStore(tempDir, delayMillis = 0L)
            assertEquals("unsent parent draft", afterRollbackStore.read(host.id, "parent")?.text)
            assertEquals(1, afterRollbackStore.read(host.id, "parent")?.annotations?.size)
            assertEquals(listOf("u-parent"), afterRollbackStore.read(host.id, "parent")?.unsent?.map { it.id })
            assertEquals("unsent child draft", afterRollbackStore.read(host.id, "child")?.text)
            assertEquals("unsent grandchild draft", afterRollbackStore.read(host.id, "grandchild")?.text)
            assertEquals("unrelated session draft", afterRollbackStore.read(host.id, "other")?.text)

            // Re-opening sessions after rollback restores all drafts into fresh SessionModels.
            val reopenedParent = host.sessionModel("parent")
            assertEquals("unsent parent draft", reopenedParent.state.value.draft)
            assertEquals(1, reopenedParent.state.value.annotations.size)
            assertEquals(listOf("u-parent"), reopenedParent.state.value.unsent.map { it.id })
            assertEquals("unsent child draft", host.sessionModel("child").state.value.draft)
            assertEquals("unsent grandchild draft", host.sessionModel("grandchild").state.value.draft)
        } finally {
            host.stop()
        }
    }

    @Test
    fun `deleteSession clears parent and sub-session drafts only after RPC succeeds while preserving unrelated drafts`(
        @TempDir tempDir: File,
    ) = runBlocking {
        val deleteGate = CompletableDeferred<Unit>()
        val channel = channelWithSessions(
            sessions = seedSessionTree(),
            onDelete = { deleteGate.await() },
        )
        val drafts = DraftStore(tempDir, delayMillis = 0L)
        val host = sampleHost(channel, drafts)
        try {
            host.refreshAll()

            host.sessionModel("parent").updateDraft("parent draft")
            host.sessionModel("child").updateDraft("child draft")
            host.sessionModel("grandchild").updateDraft("grandchild draft")
            host.sessionModel("other").updateDraft("other draft")
            drafts.flushNow()

            host.deleteSession("parent")

            // Still present while in flight.
            assertEquals("parent draft", host.readDraft("parent")?.text)
            assertEquals("child draft", host.readDraft("child")?.text)
            assertEquals("grandchild draft", host.readDraft("grandchild")?.text)

            // Confirm deletion on host.
            deleteGate.complete(Unit)
            drafts.flushNow()

            assertEquals(setOf("other"), host.state.value.sessions.map { it.id }.toSet())
            assertNull(host.readDraft("parent"))
            assertNull(host.readDraft("child"))
            assertNull(host.readDraft("grandchild"))
            assertEquals("other draft", host.readDraft("other")?.text)

            // Confirm disk persistence matches cleared state.
            val reloadedStore = DraftStore(tempDir, delayMillis = 0L)
            assertNull(reloadedStore.read(host.id, "parent"))
            assertNull(reloadedStore.read(host.id, "child"))
            assertNull(reloadedStore.read(host.id, "grandchild"))
            assertEquals("other draft", reloadedStore.read(host.id, "other")?.text)
        } finally {
            host.stop()
        }
    }

    @Test
    fun `dust-dissolve hold commit settle preserves drafts on failure and clears tree drafts on confirmation`(
        @TempDir tempDir: File,
    ) = runBlocking {
        val channel = channelWithSessions(sessions = seedSessionTree())
        val drafts = DraftStore(tempDir, delayMillis = 0L)
        val host = sampleHost(channel, drafts)
        try {
            host.refreshAll()

            host.sessionModel("parent").updateDraft("parent dust draft")
            host.sessionModel("child").updateDraft("child dust draft")
            host.sessionModel("grandchild").updateDraft("grandchild dust draft")
            host.sessionModel("other").updateDraft("other dust draft")
            drafts.flushNow()

            // 1. Failure after commit restores summaries and keeps all drafts intact.
            val (tokenAfterCommit, heldIds) = host.holdDeleteSession("parent")
            assertEquals(setOf("parent", "child", "grandchild"), heldIds)
            host.commitDeleteSession("parent", tokenAfterCommit)
            assertEquals(setOf("other"), host.state.value.sessions.map { it.id }.toSet())
            assertEquals("parent dust draft", host.readDraft("parent")?.text)
            assertEquals("child dust draft", host.readDraft("child")?.text)
            assertEquals("grandchild dust draft", host.readDraft("grandchild")?.text)

            host.settleDeleteSession("parent", tokenAfterCommit, deleted = false)
            drafts.flushNow()
            assertEquals(
                setOf("parent", "child", "grandchild", "other"),
                host.state.value.sessions.map { it.id }.toSet(),
            )
            assertEquals("parent dust draft", DraftStore(tempDir, delayMillis = 0L).read(host.id, "parent")?.text)
            assertEquals("child dust draft", DraftStore(tempDir, delayMillis = 0L).read(host.id, "child")?.text)
            assertEquals("grandchild dust draft", DraftStore(tempDir, delayMillis = 0L).read(host.id, "grandchild")?.text)

            // 2. Failure before commit (while holding) leaves summaries and drafts untouched even if a late commit fires.
            val (tokenBeforeCommit, _) = host.holdDeleteSession("parent")
            host.settleDeleteSession("parent", tokenBeforeCommit, deleted = false)
            host.commitDeleteSession("parent", tokenBeforeCommit)
            assertEquals(
                setOf("parent", "child", "grandchild", "other"),
                host.state.value.sessions.map { it.id }.toSet(),
            )
            assertEquals("parent dust draft", host.readDraft("parent")?.text)
            assertEquals("child dust draft", host.readDraft("child")?.text)

            // 3. Host emits session.removed for parent while holding (setting hostConfirmed=true so commitDelete pops
            // HostCache.pendingDeletes before settleDeleteSession runs): child & grandchild drafts still clear on settle.
            val (tokenConfirmedDuringHold, _) = host.holdDeleteSession("parent")
            channel.emitEvent(
                "session.removed",
                buildJsonObject {
                    put("sessionId", "parent")
                    put("rev", 10)
                },
            )
            host.commitDeleteSession("parent", tokenConfirmedDuringHold)
            assertEquals(setOf("other"), host.state.value.sessions.map { it.id }.toSet())
            assertEquals("child dust draft", host.readDraft("child")?.text)
            assertEquals("grandchild dust draft", host.readDraft("grandchild")?.text)

            host.settleDeleteSession("parent", tokenConfirmedDuringHold, deleted = true)
            drafts.flushNow()
            val reloadedStore = DraftStore(tempDir, delayMillis = 0L)
            assertNull(reloadedStore.read(host.id, "parent"))
            assertNull(reloadedStore.read(host.id, "child"))
            assertNull(reloadedStore.read(host.id, "grandchild"))
            assertEquals("other dust draft", reloadedStore.read(host.id, "other")?.text)
        } finally {
            host.stop()
        }
    }

    @Test
    fun `editing a re-opened session while delete is in flight keeps newest edit on rollback and cleans up on success`(
        @TempDir tempDir: File,
    ) = runBlocking {
        var attempt = 0
        val firstGate = CompletableDeferred<Unit>()
        val secondGate = CompletableDeferred<Unit>()
        val channel = channelWithSessions(
            sessions = seedSessionTree(),
            onDelete = {
                attempt += 1
                if (attempt == 1) firstGate.await() else secondGate.await()
            },
        )
        val drafts = DraftStore(tempDir, delayMillis = 0L)
        val host = sampleHost(channel, drafts)
        try {
            host.refreshAll()
            host.sessionModel("parent").updateDraft("initial parent")
            host.sessionModel("child").updateDraft("initial child")
            drafts.flushNow()

            // First attempt fails after user re-opens parent and edits draft while delete is in flight.
            host.deleteSession("parent")
            val reopenedDuringFirst = host.sessionModel("parent")
            assertEquals("initial parent", reopenedDuringFirst.state.value.draft)
            reopenedDuringFirst.updateDraft("edited while deleting")

            firstGate.completeExceptionally(HostRpcException("timeout", "Request timed out"))
            drafts.flushNow()

            // Newest edit must NOT be overwritten or cleared on rollback.
            assertEquals("edited while deleting", reopenedDuringFirst.state.value.draft)
            assertEquals("edited while deleting", DraftStore(tempDir, delayMillis = 0L).read(host.id, "parent")?.text)
            assertEquals("initial child", DraftStore(tempDir, delayMillis = 0L).read(host.id, "child")?.text)

            // Second attempt succeeds after a transient re-open during delete: zombie model is disposed and drafts cleared.
            host.deleteSession("parent")
            val reopenedDuringSecond = host.sessionModel("parent")
            reopenedDuringSecond.updateDraft("transient edit")
            assertTrue(reopenedDuringSecond.isScopeActive)

            secondGate.complete(Unit)
            drafts.flushNow()

            assertFalse(reopenedDuringSecond.isScopeActive)
            assertNull(DraftStore(tempDir, delayMillis = 0L).read(host.id, "parent"))
            assertNull(DraftStore(tempDir, delayMillis = 0L).read(host.id, "child"))
        } finally {
            host.stop()
        }
    }

    @Test
    fun `stale delete tokens cannot clear drafts after rollback or superseding delete`(
        @TempDir tempDir: File,
    ) = runBlocking {
        val channel = channelWithSessions(sessions = seedSessionTree())
        val drafts = DraftStore(tempDir, delayMillis = 0L)
        val host = sampleHost(channel, drafts)
        try {
            host.refreshAll()
            host.sessionModel("parent").updateDraft("keep parent")
            host.sessionModel("child").updateDraft("keep child")
            drafts.flushNow()

            val token1 = host.deleteSessionNow("parent")
            host.settleDeleteSession("parent", token1, deleted = false)

            // Stale confirmation with already-rolled-back token1 must not wipe drafts.
            host.settleDeleteSession("parent", token1, deleted = true)
            drafts.flushNow()
            assertNotNull(DraftStore(tempDir, delayMillis = 0L).read(host.id, "parent"))
            assertEquals("keep parent", host.readDraft("parent")?.text)
            assertEquals("keep child", host.readDraft("child")?.text)

            // Rapid back-to-back delete attempts allocate distinct tokens; stale token2 cannot settle token3.
            val token2 = host.deleteSessionNow("parent")
            val token3 = host.deleteSessionNow("parent")
            assertNotEquals(token2, token3)

            host.settleDeleteSession("parent", token2, deleted = true)
            assertEquals("keep parent", host.readDraft("parent")?.text)
            assertEquals("keep child", host.readDraft("child")?.text)

            // Confirming token3 still clears both parent and child drafts carried over from token2.
            host.settleDeleteSession("parent", token3, deleted = true)
            drafts.flushNow()
            assertNull(DraftStore(tempDir, delayMillis = 0L).read(host.id, "parent"))
            assertNull(DraftStore(tempDir, delayMillis = 0L).read(host.id, "child"))
        } finally {
            host.stop()
        }
    }
}
