package cn.sparkon.tutti.share

import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.runBlocking
import kotlinx.serialization.json.JsonNull
import kotlinx.serialization.json.buildJsonObject
import kotlinx.serialization.json.put
import org.junit.jupiter.api.AfterEach
import org.junit.jupiter.api.Assertions.assertEquals
import org.junit.jupiter.api.Assertions.assertFalse
import org.junit.jupiter.api.Assertions.assertTrue
import org.junit.jupiter.api.BeforeEach
import org.junit.jupiter.api.Test
import org.junit.jupiter.api.io.TempDir
import cn.sparkon.tutti.app.HostModel
import cn.sparkon.tutti.app.KettuStrings
import cn.sparkon.tutti.app.SharedAttachmentUpload
import cn.sparkon.tutti.ui.composer.MAX_ATTACHMENTS_PER_MESSAGE
import sh.kettu.kit.client.FixtureChannel
import sh.kettu.kit.model.Attachment
import sh.kettu.kit.model.DraftStore
import sh.kettu.kit.remote.KnownHost
import java.io.ByteArrayInputStream
import java.io.File
import java.io.IOException
import java.util.concurrent.atomic.AtomicInteger

class SharedFilesLimitTest {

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

    @Test
    fun `copySharedSources stops at 20 files without opening excess items`(@TempDir tempDir: File) {
        val opened = AtomicInteger(0)
        val sources = (1..25).map { idx ->
            {
                opened.incrementAndGet()
                SharedFileSource(
                    displayName = "file-$idx.txt",
                    reportedSize = 5L,
                    mimeType = "text/plain",
                    openStream = { ByteArrayInputStream("hello".toByteArray()) },
                )
            }
        }

        val copies = copySharedSources(root = tempDir, sources = sources)

        assertEquals(MAX_ATTACHMENTS_PER_MESSAGE, copies.files.size)
        assertEquals(5, copies.skippedOverLimit)
        assertEquals(MAX_ATTACHMENTS_PER_MESSAGE, opened.get())
        assertEquals(MAX_ATTACHMENTS_PER_MESSAGE, tempDir.listFiles()?.size ?: 0)
        assertTrue(copies.tooLarge.isEmpty())
        assertTrue(copies.unreadable.isEmpty())

        val summary = sharedFileSummaryLines(copies)
        assertTrue(summary.any { it.contains("Up to 20 attachments per message.") }, summary.toString())
    }

    @Test
    fun `SessionModel attachShared discards copies dropped by attachment limit`(@TempDir tempDir: File) = runBlocking {
        val uploaded = AtomicInteger(0)
        val channel = FixtureChannel(fallback = { _, _ -> JsonNull })
            .handle("attachments.add") {
                val id = "att-${uploaded.incrementAndGet()}"
                buildJsonObject {
                    put("id", id)
                    put("type", "file")
                    put("mimeType", "text/plain")
                    put("name", "$id.txt")
                    put("size", 3)
                }
            }
        val drafts = DraftStore(tempDir, delayMillis = 0L)
        val host = HostModel(
            knownHost = KnownHost(name = "Mac", publicKey = ByteArray(32) { 5 }),
            channel = channel,
            deviceCache = null,
            dispatcher = Dispatchers.Unconfined,
            drafts = drafts,
        )
        try {
            val session = host.sessionModel("sess-share-limit")
            val existing = (1..18).map { i ->
                Attachment(id = "pre-$i", type = "file", mimeType = "text/plain", name = "pre-$i.txt", size = 1)
            }
            session.adoptPreSessionDraft(text = "", attachments = existing)

            val discarded = mutableListOf<Int>()
            val loaded = mutableListOf<Int>()
            val uploads = (1..5).map { i ->
                SharedAttachmentUpload(
                    load = {
                        loaded += i
                        Triple("abc".toByteArray(), "text/plain", "shared-$i.txt")
                    },
                    discard = { discarded += i },
                )
            }

            session.attachShared(uploads)

            assertEquals(listOf(1, 2), loaded)
            assertEquals(setOf(1, 2, 3, 4, 5), discarded.toSet())
            assertEquals(MAX_ATTACHMENTS_PER_MESSAGE, session.state.value.attachments.size)
        } finally {
            host.stop()
            drafts.flushNow()
        }
    }

    @Test
    fun `SessionModel attachShared discards copy only after upload succeeds`(@TempDir tempDir: File) = runBlocking {
        val shareRoot = File(tempDir, "shared-in")
        val copies = copySharedSources(
            root = shareRoot,
            sources = listOf(
                {
                    SharedFileSource(
                        displayName = "notes.txt",
                        reportedSize = 5L,
                        mimeType = "text/plain",
                        openStream = { ByteArrayInputStream("hello".toByteArray()) },
                    )
                },
            ),
        )
        val shared = copies.files.single()
        val copyFile = File(shared.path)
        assertTrue(copyFile.exists())

        var existedDuringUpload = false
        val channel = FixtureChannel(fallback = { _, _ -> JsonNull })
            .handle("attachments.add") {
                existedDuringUpload = copyFile.exists()
                buildJsonObject {
                    put("id", "att-ok")
                    put("type", "file")
                    put("mimeType", "text/plain")
                    put("name", "notes.txt")
                    put("size", 5)
                }
            }
        val drafts = DraftStore(File(tempDir, "drafts"), delayMillis = 0L)
        val host = HostModel(
            knownHost = KnownHost(name = "Mac", publicKey = ByteArray(32) { 6 }),
            channel = channel,
            deviceCache = null,
            dispatcher = Dispatchers.Unconfined,
            drafts = drafts,
        )
        try {
            val session = host.sessionModel("sess-share-success")
            session.attachShared(listOf(shared.toAttachmentUploadIn(shareRoot, Dispatchers.Unconfined)))

            assertTrue(existedDuringUpload, "Shared copy must remain on disk until upload completes")
            assertFalse(copyFile.exists(), "Shared copy must be discarded after upload succeeds")
            assertEquals(listOf("att-ok"), session.state.value.attachments.map { it.id })
            assertTrue(session.state.value.attachmentErrors.isEmpty())
        } finally {
            host.stop()
            drafts.flushNow()
        }
    }

    @Test
    fun `SessionModel attachShared keeps copy when attachment upload fails`(@TempDir tempDir: File) = runBlocking {
        val shareRoot = File(tempDir, "shared-in")
        val copies = copySharedSources(
            root = shareRoot,
            sources = listOf(
                {
                    SharedFileSource(
                        displayName = "photo.txt",
                        reportedSize = 5L,
                        mimeType = "text/plain",
                        openStream = { ByteArrayInputStream("hello".toByteArray()) },
                    )
                },
            ),
        )
        val shared = copies.files.single()
        val copyFile = File(shared.path)
        assertTrue(copyFile.exists())

        val channel = FixtureChannel(fallback = { _, _ -> JsonNull })
            .fail("attachments.add", "unavailable", "Upload rejected")
        val drafts = DraftStore(File(tempDir, "drafts"), delayMillis = 0L)
        val host = HostModel(
            knownHost = KnownHost(name = "Mac", publicKey = ByteArray(32) { 7 }),
            channel = channel,
            deviceCache = null,
            dispatcher = Dispatchers.Unconfined,
            drafts = drafts,
        )
        try {
            val session = host.sessionModel("sess-share-fail")
            session.attachShared(listOf(shared.toAttachmentUploadIn(shareRoot, Dispatchers.Unconfined)))

            assertTrue(copyFile.exists(), "Shared copy must stay on disk after failed upload")
            assertTrue(session.state.value.attachments.isEmpty())
            assertEquals(listOf("Upload rejected"), session.state.value.attachmentErrors)
        } finally {
            host.stop()
            drafts.flushNow()
        }
    }

    @Test
    fun `SessionModel attachShared keeps copy when load throws`(@TempDir tempDir: File) = runBlocking {
        val shareRoot = File(tempDir, "shared-in")
        val copies = copySharedSources(
            root = shareRoot,
            sources = listOf(
                {
                    SharedFileSource(
                        displayName = "broken.txt",
                        reportedSize = 5L,
                        mimeType = "text/plain",
                        openStream = { ByteArrayInputStream("hello".toByteArray()) },
                    )
                },
            ),
        )
        val shared = copies.files.single()
        val copyFile = File(shared.path)
        assertTrue(copyFile.exists())

        val drafts = DraftStore(File(tempDir, "drafts"), delayMillis = 0L)
        val host = HostModel(
            knownHost = KnownHost(name = "Mac", publicKey = ByteArray(32) { 8 }),
            channel = FixtureChannel(fallback = { _, _ -> JsonNull }),
            deviceCache = null,
            dispatcher = Dispatchers.Unconfined,
            drafts = drafts,
        )
        try {
            val session = host.sessionModel("sess-share-read-fail")
            var discardCalls = 0
            session.attachShared(
                listOf(
                    SharedAttachmentUpload(
                        load = { throw IOException("Read failed") },
                        discard = {
                            discardCalls += 1
                            copyFile.parentFile?.deleteRecursively()
                        },
                    ),
                ),
            )

            assertEquals(0, discardCalls)
            assertTrue(copyFile.exists(), "Shared copy must stay on disk when preparing fails")
            assertTrue(session.state.value.attachments.isEmpty())
            assertEquals(listOf("Read failed"), session.state.value.attachmentErrors)
        } finally {
            host.stop()
            drafts.flushNow()
        }
    }
}
