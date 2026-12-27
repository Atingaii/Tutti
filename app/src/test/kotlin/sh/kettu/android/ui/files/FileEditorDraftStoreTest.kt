package cn.sparkon.tutti.ui.files

import org.junit.jupiter.api.Assertions.assertEquals
import org.junit.jupiter.api.Assertions.assertFalse
import org.junit.jupiter.api.Assertions.assertNotNull
import org.junit.jupiter.api.Assertions.assertNull
import org.junit.jupiter.api.Assertions.assertTrue
import org.junit.jupiter.api.Test
import org.junit.jupiter.api.io.TempDir
import cn.sparkon.tutti.app.HostModel
import cn.sparkon.tutti.app.clearLocalCaches
import cn.sparkon.tutti.app.purgeHostLocalDraftsAndCache
import sh.kettu.kit.client.FixtureChannel
import sh.kettu.kit.model.DeviceCache
import sh.kettu.kit.model.DraftStore
import sh.kettu.kit.model.NewSessionDraftStore
import sh.kettu.kit.remote.ChannelMessage
import sh.kettu.kit.remote.ClosingReason
import sh.kettu.kit.remote.KnownHost
import sh.kettu.kit.remote.KnownHostStore
import java.io.File
import java.util.concurrent.CountDownLatch
import java.util.concurrent.Executors
import java.util.concurrent.TimeUnit
import kotlinx.coroutines.Dispatchers

class FileEditorDraftStoreTest {

    @Test
    fun `persists and restores draft across store instances without losing unsaved state`(@TempDir tempDir: File) {
        val draftDir = File(tempDir, "file_editor_drafts")
        val storeA = FileEditorDraftStore(draftDir)
        val id = FileEditorDraftStore.newDraftId()
        val now = 1_800_000_000_000L

        assertTrue(
            storeA.save(
                id,
                FileEditorDraft(
                    hostId = "host-1",
                    projectPath = "/work/app",
                    filePath = "src/Main.kt",
                    text = "fun main() = println(\"edited\")",
                    baseVersion = "sha256-v1",
                    selectionStart = 12,
                    selectionEnd = 18,
                    updatedAtMs = now,
                ),
            ),
        )

        // Simulate process death by constructing a fresh store over the same private directory.
        val storeB = FileEditorDraftStore(draftDir)
        val restored = storeB.readMatching(
            draftId = id,
            hostId = "host-1",
            projectPath = "/work/app",
            filePath = "src/Main.kt",
            nowMs = now + 60_000L,
        )
        assertNotNull(restored)
        assertEquals("fun main() = println(\"edited\")", restored!!.text)
        assertEquals("sha256-v1", restored.baseVersion)

        val initial = resolveFileEditorInitialState(
            initialText = "fun main() = println(\"original\")",
            initialVersion = "sha256-v1",
            restoredDraft = restored,
            hostLoaded = true,
        )
        assertEquals("fun main() = println(\"original\")", initial.baseText)
        assertEquals("sha256-v1", initial.fileVersion)
        assertEquals("fun main() = println(\"edited\")", initial.editorText)
        assertEquals(12, initial.selectionStart)
        assertEquals(18, initial.selectionEnd)
        assertTrue(initial.editorText != initial.baseText)

        // Draft must not restore into a different file, project, or host.
        assertNull(storeB.readMatching(id, "host-1", "/work/app", "src/Other.kt", nowMs = now + 60_000L))
        assertNull(storeB.readMatching(id, "host-2", "/work/app", "src/Main.kt", nowMs = now + 60_000L))

        // Delete removes the draft immediately (as on save or discard).
        storeB.delete(id)
        assertNull(storeB.readMatching(id, "host-1", "/work/app", "src/Main.kt", nowMs = now + 60_000L))
        assertEquals(0, draftDir.listFiles().orEmpty().size)
    }

    @Test
    fun `restoring against a file that changed on the computer keeps old baseVersion for conflict detection`() {
        val draft = FileEditorDraft(
            hostId = "host-1",
            projectPath = "/work/app",
            filePath = "README.md",
            text = "phone edit",
            baseVersion = "sha256-v1",
            selectionStart = 5,
            selectionEnd = 5,
            updatedAtMs = 1_000L,
        )
        val initial = resolveFileEditorInitialState(
            initialText = "computer changed this file",
            initialVersion = "sha256-v2",
            restoredDraft = draft,
            hostLoaded = true,
        )

        // Keeps original baseVersion so saving sends v1 and triggers host conflict dialog.
        assertEquals("sha256-v1", initial.fileVersion)
        assertEquals("phone edit", initial.editorText)
        assertTrue(initial.restoredNeedsResolution)

        // Even if the computer's new text happens to equal the draft text, version drift still marks unsaved.
        val identicalTextDrift = resolveFileEditorInitialState(
            initialText = "phone edit",
            initialVersion = "sha256-v2",
            restoredDraft = draft,
            hostLoaded = true,
        )
        assertEquals("sha256-v1", identicalTextDrift.fileVersion)
        assertTrue(identicalTextDrift.restoredNeedsResolution)
    }

    @Test
    fun `prunes expired drafts, corrupt files, stale temps, and rejects invalid draft ids`(@TempDir tempDir: File) {
        val draftDir = File(tempDir, "file_editor_drafts")
        val store = FileEditorDraftStore(draftDir)
        val now = 2_000_000_000_000L
        val oldId = "draft-old"
        val freshId = "draft-fresh"

        assertTrue(
            store.save(
                oldId,
                FileEditorDraft(
                    hostId = "h",
                    projectPath = "/p",
                    filePath = "a.txt",
                    text = "old",
                    baseVersion = "v1",
                    updatedAtMs = now - FileEditorDraftStore.DEFAULT_TTL_MS - 1_000L,
                ),
            ),
        )
        assertTrue(
            store.save(
                freshId,
                FileEditorDraft(
                    hostId = "h",
                    projectPath = "/p",
                    filePath = "b.txt",
                    text = "fresh",
                    baseVersion = "v1",
                    updatedAtMs = now - 5_000L,
                ),
            ),
        )
        File(draftDir, "corrupt.json").writeText("{not-json")
        val staleTmp = File(draftDir, "stale.tmp").apply {
            writeText("partial")
            setLastModified(now - 2L * 60L * 60L * 1000L)
        }

        store.pruneExpired(nowMs = now)

        assertNull(store.readMatching(oldId, "h", "/p", "a.txt", nowMs = now))
        assertNotNull(store.readMatching(freshId, "h", "/p", "b.txt", nowMs = now))
        assertFalse(File(draftDir, "corrupt.json").exists())
        assertFalse(staleTmp.exists())

        // Path traversal / invalid IDs are rejected without touching parent directories.
        assertFalse(FileEditorDraftStore.isValidDraftId("../escape"))
        assertFalse(
            store.save(
                "../escape",
                FileEditorDraft(
                    hostId = "h",
                    projectPath = "/p",
                    filePath = "a.txt",
                    text = "x",
                    updatedAtMs = now,
                ),
            ),
        )
        assertNull(store.readMatching("../escape", "h", "/p", "a.txt", nowMs = now))
    }

    @Test
    fun `stores multi-megabyte file draft on disk cleanly outside Bundle limits`(@TempDir tempDir: File) {
        val store = FileEditorDraftStore(File(tempDir, "drafts"))
        val id = FileEditorDraftStore.newDraftId()
        val largeContent = "line of code 1234567890\n".repeat(100_000) // ~2.4 MB (> Android 1 MB Binder limit)
        val now = 3_000_000_000_000L

        assertTrue(
            store.save(
                id,
                FileEditorDraft(
                    hostId = "h",
                    projectPath = "/p",
                    filePath = "big.html",
                    text = largeContent,
                    baseVersion = "v-big",
                    updatedAtMs = now,
                ),
            ),
        )

        val restored = store.readMatching(id, "h", "/p", "big.html", nowMs = now + 1000L)
        assertNotNull(restored)
        assertEquals(largeContent.length, restored!!.text.length)
        assertEquals(largeContent, restored.text)
    }

    @Test
    fun `late save after closeAndDelete is rejected inside the lock and leaves no file behind`(@TempDir tempDir: File) {
        val draftDir = File(tempDir, "file_editor_drafts")
        val store = FileEditorDraftStore(draftDir)
        val id = FileEditorDraftStore.newDraftId()
        val session = store.beginSession(id, "host-1")
        val now = 4_000_000_000_000L
        val draft = FileEditorDraft(
            hostId = "host-1",
            projectPath = "/work/app",
            filePath = "Secret.kt",
            text = "unsaved edit",
            baseVersion = "v1",
            updatedAtMs = now,
        )

        assertTrue(store.save(session, draft))
        // Simulate background persistDraftSnapshot having already passed an outer closed flag
        // before the main thread discards/saves-and-closes the editor.
        store.closeAndDelete(id)

        assertFalse(store.save(session, draft.copy(text = "stale background write")))
        assertFalse(store.save(id, draft.copy(text = "stale direct write")))
        assertNull(store.readMatching(id, "host-1", "/work/app", "Secret.kt", nowMs = now + 1_000L))
        assertEquals(0, draftDir.listFiles().orEmpty().size)
    }

    @Test
    fun `delete without closing still allows subsequent saves while editor stays open`(@TempDir tempDir: File) {
        val draftDir = File(tempDir, "file_editor_drafts")
        val store = FileEditorDraftStore(draftDir)
        val id = FileEditorDraftStore.newDraftId()
        val session = store.beginSession(id, "host-1")
        val now = 4_100_000_000_000L
        val draft = FileEditorDraft(
            hostId = "host-1",
            projectPath = "/work/app",
            filePath = "Main.kt",
            text = "edit 1",
            baseVersion = "v1",
            updatedAtMs = now,
        )

        assertTrue(store.save(session, draft))
        store.delete(id)
        assertNull(store.readMatching(id, "host-1", "/work/app", "Main.kt", nowMs = now + 1_000L))

        assertTrue(store.save(session, draft.copy(text = "edit 2", updatedAtMs = now + 2_000L)))
        assertEquals(
            "edit 2",
            store.readMatching(id, "host-1", "/work/app", "Main.kt", nowMs = now + 3_000L)?.text,
        )
    }

    @Test
    fun `removeHost deletes only that host drafts and rejects in-flight saves for its old session`(@TempDir tempDir: File) {
        val draftDir = File(tempDir, "file_editor_drafts")
        val store = FileEditorDraftStore(draftDir)
        val now = 5_000_000_000_000L
        val idA1 = FileEditorDraftStore.newDraftId()
        val idA2 = FileEditorDraftStore.newDraftId()
        val idB = FileEditorDraftStore.newDraftId()

        val sessionA1 = store.beginSession(idA1, "host-a")
        val sessionA2 = store.beginSession(idA2, "host-a")
        val sessionB = store.beginSession(idB, "host-b")

        assertTrue(
            store.save(
                sessionA1,
                FileEditorDraft(
                    hostId = "host-a",
                    projectPath = "/repo",
                    filePath = "a.kt",
                    text = "secret a",
                    updatedAtMs = now,
                ),
            ),
        )
        assertTrue(
            store.save(
                sessionB,
                FileEditorDraft(
                    hostId = "host-b",
                    projectPath = "/repo",
                    filePath = "b.kt",
                    text = "keep b",
                    updatedAtMs = now,
                ),
            ),
        )
        // Simulate a leftover temp file for host-a as well.
        File(draftDir, "$idA1.tmp").writeText("partial")

        store.removeHost("host-a")

        assertNull(store.readMatching(idA1, "host-a", "/repo", "a.kt", nowMs = now + 1_000L))
        assertFalse(File(draftDir, "$idA1.tmp").exists())
        assertEquals("keep b", store.readMatching(idB, "host-b", "/repo", "b.kt", nowMs = now + 1_000L)?.text)

        // In-flight save from a pre-removal session for host-a (even one that hadn't written yet) must be rejected.
        assertFalse(
            store.save(
                sessionA2,
                FileEditorDraft(
                    hostId = "host-a",
                    projectPath = "/repo",
                    filePath = "unsaved-a2.kt",
                    text = "must not persist",
                    updatedAtMs = now + 2_000L,
                ),
            ),
        )
        assertNull(store.readMatching(idA2, "host-a", "/repo", "unsaved-a2.kt", nowMs = now + 3_000L))

        // Re-pairing host-a later starts a new session and can save again.
        val idA3 = FileEditorDraftStore.newDraftId()
        val freshSessionA = store.beginSession(idA3, "host-a")
        assertTrue(
            store.save(
                freshSessionA,
                FileEditorDraft(
                    hostId = "host-a",
                    projectPath = "/repo",
                    filePath = "new.kt",
                    text = "after repair",
                    updatedAtMs = now + 4_000L,
                ),
            ),
        )
        assertEquals("after repair", store.readMatching(idA3, "host-a", "/repo", "new.kt", nowMs = now + 5_000L)?.text)
    }

    @Test
    fun `clearAll removes every host draft and rejects in-flight saves from prior sessions`(@TempDir tempDir: File) {
        val draftDir = File(tempDir, "file_editor_drafts")
        val store = FileEditorDraftStore(draftDir)
        val now = 6_000_000_000_000L
        val id1 = FileEditorDraftStore.newDraftId()
        val id2 = FileEditorDraftStore.newDraftId()
        val idPending = FileEditorDraftStore.newDraftId()

        val s1 = store.beginSession(id1, "host-1")
        val s2 = store.beginSession(id2, "host-2")
        val sPending = store.beginSession(idPending, "host-1")

        assertTrue(
            store.save(
                s1,
                FileEditorDraft(hostId = "host-1", projectPath = "/p", filePath = "1.kt", text = "one", updatedAtMs = now),
            ),
        )
        assertTrue(
            store.save(
                s2,
                FileEditorDraft(hostId = "host-2", projectPath = "/p", filePath = "2.kt", text = "two", updatedAtMs = now),
            ),
        )
        assertTrue(store.totalBytes() > 0L)

        store.clearAll()

        assertEquals(0L, store.totalBytes())
        assertEquals(0, draftDir.listFiles().orEmpty().size)
        assertNull(store.readMatching(id1, "host-1", "/p", "1.kt", nowMs = now + 1_000L))
        assertNull(store.readMatching(id2, "host-2", "/p", "2.kt", nowMs = now + 1_000L))
        assertFalse(
            store.save(
                sPending,
                FileEditorDraft(
                    hostId = "host-1",
                    projectPath = "/p",
                    filePath = "late.kt",
                    text = "must not resurrect",
                    updatedAtMs = now + 2_000L,
                ),
            ),
        )
        assertEquals(0, draftDir.listFiles().orEmpty().size)
    }

    @Test
    fun `concurrent closeAndDelete and background save never leave a resurrected file on disk`(@TempDir tempDir: File) {
        val draftDir = File(tempDir, "file_editor_drafts")
        val store = FileEditorDraftStore(draftDir)
        val pool = Executors.newFixedThreadPool(2)
        try {
            repeat(50) { i ->
                val id = FileEditorDraftStore.newDraftId()
                val session = store.beginSession(id, "host-race")
                val draft = FileEditorDraft(
                    hostId = "host-race",
                    projectPath = "/work/repo",
                    filePath = "Race$i.kt",
                    text = "payload-$i",
                    baseVersion = "v1",
                    updatedAtMs = 7_000_000_000_000L + i,
                )
                val ready = CountDownLatch(2)
                val go = CountDownLatch(1)
                val writer = pool.submit {
                    ready.countDown()
                    go.await(5, TimeUnit.SECONDS)
                    store.save(session, draft)
                }
                val closer = pool.submit {
                    ready.countDown()
                    go.await(5, TimeUnit.SECONDS)
                    store.closeAndDelete(id)
                }
                assertTrue(ready.await(5, TimeUnit.SECONDS))
                go.countDown()
                writer.get(5, TimeUnit.SECONDS)
                closer.get(5, TimeUnit.SECONDS)

                assertNull(
                    store.readMatching(id, "host-race", "/work/repo", "Race$i.kt", nowMs = 7_000_000_001_000L),
                    "iteration $i resurrected a closed draft",
                )
            }
            assertEquals(0, draftDir.listFiles().orEmpty().size)
        } finally {
            pool.shutdownNow()
        }
    }

    @Test
    fun `purgeHostLocalDraftsAndCache, HostModel forgetsDevice, and clearLocalCaches all clear file editor drafts`(@TempDir tempDir: File) {
        val now = 8_000_000_000_000L
        val knownHosts = KnownHostStore(File(tempDir, "known_hosts.json"))
        val deviceCache = DeviceCache(File(tempDir, "device_cache"))
        val sessionDrafts = DraftStore(File(tempDir, "session_drafts"), delayMillis = 0L)
        val newSessionDrafts = NewSessionDraftStore(File(tempDir, "new_session_drafts"), delayMillis = 0L)
        val editorDrafts = FileEditorDraftStore(File(tempDir, "file_editor_drafts"))
        val cacheDir = File(tempDir, "cache").apply { mkdirs() }

        val host1 = KnownHost(
            name = "Host One",
            publicKey = ByteArray(32) { 1 },
        )
        val host2 = KnownHost(
            name = "Host Two",
            publicKey = ByteArray(32) { 2 },
        )
        val host3 = KnownHost(
            name = "Host Three",
            publicKey = ByteArray(32) { 3 },
        )
        knownHosts.save(host1)
        knownHosts.save(host2)
        knownHosts.save(host3)

        val d1 = FileEditorDraftStore.newDraftId()
        val d2 = FileEditorDraftStore.newDraftId()
        val d3 = FileEditorDraftStore.newDraftId()
        assertTrue(editorDrafts.save(d1, FileEditorDraft(hostId = host1.id, projectPath = "/p", filePath = "a.kt", text = "s1", updatedAtMs = now)))
        assertTrue(editorDrafts.save(d2, FileEditorDraft(hostId = host2.id, projectPath = "/p", filePath = "b.kt", text = "s2", updatedAtMs = now)))
        assertTrue(editorDrafts.save(d3, FileEditorDraft(hostId = host3.id, projectPath = "/p", filePath = "c.kt", text = "s3", updatedAtMs = now)))

        // 1. AppModel.removeHost path purges host-1's file-editor drafts while leaving others intact.
        purgeHostLocalDraftsAndCache(
            hostId = host1.id,
            knownHostStore = knownHosts,
            deviceCache = deviceCache,
            drafts = sessionDrafts,
            newSessionDraftStore = newSessionDrafts,
            fileEditorDrafts = editorDrafts,
        )
        assertNull(editorDrafts.readMatching(d1, host1.id, "/p", "a.kt", nowMs = now + 1_000L))
        assertNotNull(editorDrafts.readMatching(d2, host2.id, "/p", "b.kt", nowMs = now + 1_000L))
        assertNotNull(editorDrafts.readMatching(d3, host3.id, "/p", "c.kt", nowMs = now + 1_000L))

        // 2. HostModel forgetsDevice (Closing.REMOVED) wipes host-2's file-editor drafts.
        val host2Model = HostModel(
            knownHost = host2,
            channel = FixtureChannel(),
            deviceCache = deviceCache,
            dispatcher = Dispatchers.Unconfined,
            drafts = sessionDrafts,
        ).apply {
            fileEditorDraftsOverride = editorDrafts
        }
        try {
            host2Model.handleChannelMessage(ChannelMessage.Closing(ClosingReason.REMOVED))
        } finally {
            host2Model.stop()
        }
        assertNull(editorDrafts.readMatching(d2, host2.id, "/p", "b.kt", nowMs = now + 1_000L))
        assertNotNull(editorDrafts.readMatching(d3, host3.id, "/p", "c.kt", nowMs = now + 1_000L))

        // 3. Clearing all cached data clears remaining file-editor drafts too.
        File(cacheDir, "artifacts/page.html").apply { parentFile?.mkdirs(); writeText("cached") }
        var clearedIcons = false
        clearLocalCaches(
            kind = "all",
            cacheDir = cacheDir,
            deviceCache = deviceCache,
            fileEditorDrafts = editorDrafts,
            onClearSiteIcons = { clearedIcons = true },
        )
        assertTrue(clearedIcons)
        assertFalse(File(cacheDir, "artifacts").exists())
        assertNull(editorDrafts.readMatching(d3, host3.id, "/p", "c.kt", nowMs = now + 1_000L))
        assertEquals(0L, editorDrafts.totalBytes())
    }
}
