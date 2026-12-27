package cn.sparkon.tutti.ui.session

import org.junit.jupiter.api.Assertions.assertEquals
import org.junit.jupiter.api.Assertions.assertFalse
import org.junit.jupiter.api.Assertions.assertNotNull
import org.junit.jupiter.api.Assertions.assertTrue
import org.junit.jupiter.api.Test
import org.junit.jupiter.api.io.TempDir
import cn.sparkon.tutti.app.clearLocalCaches
import cn.sparkon.tutti.ui.files.FileEditorDraftStore
import sh.kettu.kit.model.DeviceCache
import java.io.File

class ThreadMediaCacheTest {

    @Test
    fun `blob cache key uses stable hostId so replays across cold starts reuse one file`(@TempDir tempDir: File) {
        val dir = File(tempDir, ThreadMediaCacheStore.DIR_NAME)
        val storeRun1 = ThreadMediaCacheStore(dir)
        val key1 = storeRun1.buildBlobKey("video", hostId = "host-abc", sessionId = "sess-1", blob = "sha256-deadbeef")
        val payload = ByteArray(4096) { (it % 127).toByte() }
        val now = 1_800_000_000_000L

        val file1 = storeRun1.write(
            key = key1,
            preferredName = "demo.mp4",
            mimeType = "video/mp4",
            fallbackExt = "mp4",
            bytes = payload,
            nowMs = now,
        )

        // Simulate cold start with a fresh store instance.
        val storeRun2 = ThreadMediaCacheStore(dir)
        val key2 = storeRun2.buildBlobKey("video", hostId = "host-abc", sessionId = "sess-1", blob = "sha256-deadbeef")
        assertEquals(key1, key2)

        val hit = storeRun2.resolveExisting(
            key = key2,
            preferredName = "demo.mp4",
            mimeType = "video/mp4",
            fallbackExt = "mp4",
            nowMs = now + 5_000L,
        )
        assertNotNull(hit)
        assertEquals(file1.canonicalFile, hit!!.canonicalFile)
        assertEquals(1, dir.listFiles().orEmpty().size)
    }

    @Test
    fun `prunes legacy orphan files, expired entries, and oldest entries past byte cap while protecting playing files`(@TempDir tempDir: File) {
        val dir = File(tempDir, ThreadMediaCacheStore.DIR_NAME).apply { mkdirs() }
        val now = 2_000_000_000_000L
        val ttl = 60_000L
        val store = ThreadMediaCacheStore(dir, maxTotalBytes = 250L, maxAgeMs = ttl)

        // Legacy file from before the naming upgrade (old hashCode_name format).
        val legacyFile = File(dir, "3f2a1b_old_video.mp4").apply {
            writeBytes(ByteArray(100) { 1 })
            setLastModified(now - 1_000L)
        }

        // Write 3 new-format files (100 bytes each = 300 bytes > 250 cap).
        val kPlaying = store.buildBlobKey("audio", "h1", "s1", "b-playing")
        val kOld = store.buildBlobKey("audio", "h1", "s1", "b-old")
        val kExpired = store.buildBlobKey("audio", "h1", "s1", "b-expired")
        val kFresh = store.buildBlobKey("audio", "h1", "s1", "b-fresh")

        val fPlaying = store.write(kPlaying, "a.m4a", "audio/mp4", "m4a", ByteArray(100) { 2 }, nowMs = now - 5_000L)
        fPlaying.setLastModified(now - 20_000L) // Oldest, but actively playing!
        store.acquirePlayback(fPlaying)

        val fExpired = store.write(kExpired, "b.m4a", "audio/mp4", "m4a", ByteArray(100) { 3 }, nowMs = now - ttl - 10_000L)
        fExpired.setLastModified(now - ttl - 10_000L)

        val fOld = store.write(kOld, "c.m4a", "audio/mp4", "m4a", ByteArray(100) { 4 }, nowMs = now - 10_000L)
        fOld.setLastModified(now - 10_000L)

        val fFresh = store.write(kFresh, "d.m4a", "audio/mp4", "m4a", ByteArray(100) { 5 }, nowMs = now)
        fFresh.setLastModified(now)

        store.prune(nowMs = now)

        assertFalse(legacyFile.exists(), "Legacy pre-upgrade file must be removed")
        assertFalse(fExpired.exists(), "Expired file must be removed")
        assertTrue(fPlaying.exists(), "Actively playing file must never be evicted")
        assertTrue(fFresh.exists(), "Newest file within cap must be kept")
        assertFalse(fOld.exists(), "Oldest non-playing file must be evicted to satisfy byte cap")
        assertEquals(200L, store.totalBytes())

        // Clearing cache skips actively playing files, then deletes them once playback ends.
        store.clear()
        assertTrue(fPlaying.exists(), "Clear cache must not delete actively playing file")
        assertFalse(fFresh.exists())

        store.releasePlayback(fPlaying)
        store.clear()
        assertFalse(fPlaying.exists())
        assertEquals(0L, store.totalBytes())
    }

    @Test
    fun `forCacheDir shares active playback leases between player and storage clear`(@TempDir tempDir: File) {
        val cacheRoot = File(tempDir, "cache").apply { mkdirs() }
        val playerStore = ThreadMediaCache.forCacheDir(cacheRoot)
        val settingsStore = ThreadMediaCache.forCacheDir(cacheRoot)
        val key = playerStore.buildBlobKey("video", "host-9", "sess-9", "blob-9")
        val file = playerStore.write(key, "clip.mp4", "video/mp4", "mp4", ByteArray(512) { 7 })
        playerStore.acquirePlayback(file)
        try {
            assertEquals(512L, settingsStore.totalBytes())
            settingsStore.clear()
            assertTrue(file.exists(), "Storage clear must respect active playback lease")
            assertEquals(512L, settingsStore.totalBytes())
        } finally {
            playerStore.releasePlayback(file)
        }
        settingsStore.clear()
        assertFalse(file.exists())
        assertEquals(0L, settingsStore.totalBytes())
    }

    @Test
    fun `clearLocalCaches media and all clear thread-media while honoring active playback`(@TempDir tempDir: File) {
        val cacheDir = File(tempDir, "cache").apply { mkdirs() }
        val deviceCache = DeviceCache(File(cacheDir, "kettu_device_cache"))
        val editorDrafts = FileEditorDraftStore(File(tempDir, "drafts"))
        val store = ThreadMediaCache.forCacheDir(cacheDir)

        val f1 = store.write(store.buildBlobKey("audio", "h1", "s1", "b1"), "a.m4a", "audio/mp4", "m4a", ByteArray(200) { 1 })
        val f2 = store.write(store.buildBlobKey("video", "h1", "s1", "b2"), "v.mp4", "video/mp4", "mp4", ByteArray(300) { 2 })
        store.acquirePlayback(f1)
        try {
            clearLocalCaches("media", cacheDir, deviceCache, editorDrafts)
            assertTrue(f1.exists(), "Playing media file must survive media cache clear")
            assertFalse(f2.exists())
        } finally {
            store.releasePlayback(f1)
        }
        clearLocalCaches("all", cacheDir, deviceCache, editorDrafts)
        assertFalse(f1.exists())
        assertEquals(0L, store.totalBytes())
    }
}
