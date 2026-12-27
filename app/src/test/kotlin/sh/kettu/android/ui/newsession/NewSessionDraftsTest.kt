package cn.sparkon.tutti.ui.newsession

import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.test.TestScope
import kotlinx.coroutines.test.UnconfinedTestDispatcher
import kotlinx.coroutines.test.runTest
import org.junit.jupiter.api.Assertions.assertEquals
import org.junit.jupiter.api.Assertions.assertFalse
import org.junit.jupiter.api.Assertions.assertNotEquals
import org.junit.jupiter.api.Assertions.assertNull
import org.junit.jupiter.api.Assertions.assertTrue
import org.junit.jupiter.api.Test
import org.junit.jupiter.api.io.TempDir
import cn.sparkon.tutti.app.NewSessionTarget
import cn.sparkon.tutti.app.SharedFile
import sh.kettu.kit.model.NewSessionDraftStore
import sh.kettu.kit.model.NewSessionPlace
import java.io.File

class NewSessionDraftsTest {
    @TempDir
    lateinit var folder: File

    /** Keeps copies in memory, by path. */
    private class Storage : NewSessionAttachmentStorage {
        val copies = linkedMapOf<String, ByteArray>()

        override fun readShared(file: SharedFile) = file.name.toByteArray() to "text/plain"
        override fun discardShared(file: SharedFile) = Unit
        override fun createThumbnail(bytes: ByteArray, mimeType: String): String? = null
        override fun readTemp(source: NewSessionPendingAttachment.LocalFile) = copies.getValue(source.path)

        override fun saveTemp(bytes: ByteArray, mimeType: String, name: String) =
            NewSessionPendingAttachment.LocalFile("copy-${copies.size}/$name", mimeType, name).also { copies[it.path] = bytes }

        override fun discardTemp(source: NewSessionPendingAttachment.LocalFile) {
            copies.remove(source.path)
        }
    }

    private val storage = Storage()
    private val app = NewSessionPlace("mac", "/app")

    private fun TestScope.drafts() = UnconfinedTestDispatcher(testScheduler).let { dispatcher ->
        NewSessionDrafts(
            store = NewSessionDraftStore(folder, delayMillis = 60_000L),
            storage = storage,
            scope = CoroutineScope(backgroundScope.coroutineContext + dispatcher),
            ioDispatcher = dispatcher,
        )
    }

    private fun NewSessionDrafts.type(
        id: String,
        text: String,
        target: NewSessionTarget = NewSessionTarget(),
        place: NewSessionPlace? = app,
        adding: Boolean = false,
    ) = keep(id, target, text, emptyList(), place, adding)

    private fun picture(name: String): suspend () -> Triple<ByteArray, String, String> =
        { Triple(byteArrayOf(1), "image/png", name) }

    @Test
    fun `text and pictures are there when the page or the app opens again`() = runTest {
        val drafts = drafts()
        val id = drafts.open(null, NewSessionTarget()).draft.id
        drafts.type(id, "Fix the crash")
        drafts.attachments(id).addPickedBatch(listOf(picture("a.png")))

        val again = drafts.open(null, NewSessionTarget())
        assertTrue(again.restored)
        assertEquals("Fix the crash", again.draft.text)
        assertEquals(app, again.draft.place)

        drafts.store.flushNow()
        val restarted = drafts()
        assertEquals(id, restarted.open(null, NewSessionTarget()).draft.id)
        val restored = restarted.attachments(id).state.value.items.single()
        assertEquals("a.png", restored.preview.name)
        assertEquals(1, storage.readTemp(restored.source).size)
    }

    @Test
    fun `a picture still being read when the page closes is kept`() = runTest {
        val drafts = drafts()
        val id = drafts.open(null, NewSessionTarget()).draft.id
        val read = CompletableDeferred<Unit>()
        drafts.type(id, "")
        drafts.attachments(id).addPickedBatch(listOf(suspend { read.await(); picture("slow.png")() }))
        assertNull(drafts.store.latest())
        read.complete(Unit)

        val again = drafts.open(null, NewSessionTarget(hostId = "mac", projectPath = "/app")).draft
        assertEquals(id, again.id)
        assertEquals(listOf("slow.png"), again.files.map { it.attachment.name })
    }

    @Test
    fun `a removed picture and a sent draft are not kept`() = runTest {
        val drafts = drafts()
        val id = drafts.open(null, NewSessionTarget()).draft.id
        val attachments = drafts.attachments(id)
        attachments.addPickedBatch(listOf(picture("a.png"), picture("b.png")))
        attachments.remove(attachments.state.value.items.first().id)
        assertEquals(listOf("b.png"), drafts.store.read(id)?.files?.map { it.attachment.name })

        drafts.type(id, "Send this")
        drafts.sent(id)
        assertNull(drafts.store.latest())
        assertTrue(attachments.state.value.isEmpty)
        assertFalse("copy-1/b.png" in storage.copies)
    }

    @Test
    fun `another project starts empty`() = runTest {
        val drafts = drafts()
        drafts.type(drafts.open(null, NewSessionTarget()).draft.id, "For the app")
        val other = drafts.open(null, NewSessionTarget(hostId = "mac", projectPath = "/site"))
        assertFalse(other.restored)
        assertEquals("", other.draft.text)
        drafts.type(other.draft.id, "For the site", place = NewSessionPlace("mac", "/site"))
        assertEquals("For the app", drafts.open(null, NewSessionTarget("mac", "/app")).draft.text)
    }

    @Test
    fun `offered text is kept once it is used`() = runTest {
        val drafts = drafts()
        val offer = NewSessionTarget(hostId = "mac", draft = "Set up the plugin")
        val id = drafts.open(null, offer).draft.id
        drafts.type(id, "Set up the plugin", offer)
        assertNull(drafts.store.latest())
        assertEquals("Set up the plugin", drafts.open(id, offer).draft.text)

        drafts.type(id, "Set up the plugin", offer, adding = true)
        assertEquals("Set up the plugin", drafts.store.latest()?.text)

        val share = NewSessionTarget(hostId = "mac", draft = "My note", draftIsTyped = true)
        val shared = drafts.open(null, share).draft.id
        assertNotEquals(id, shared)
        drafts.type(shared, "My note", share)
        assertEquals("My note", drafts.store.latest()?.text)
    }

    @Test
    fun `a page shown again has its own draft, and stays empty once sent`() = runTest {
        val drafts = drafts()
        val share = NewSessionTarget(draft = "Note", draftIsTyped = true, sharedFiles = listOf(SharedFile("/s/a.txt", "a.txt")))
        val opened = drafts.open(null, share)
        drafts.attachments(opened.draft.id).importSharedFiles(share.sharedFiles)
        drafts.type(opened.draft.id, "Note, more", share)
        val back = drafts.open(opened.draft.id, share)
        assertTrue(back.restored)
        assertEquals("Note, more", back.draft.text)
        assertEquals(1, back.draft.files.size)

        drafts.sent(opened.draft.id)
        assertTrue(drafts.open(opened.draft.id, share).draft.isEmpty)
    }
}
