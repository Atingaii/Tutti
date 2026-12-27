package cn.sparkon.tutti.app

import org.junit.jupiter.api.Assertions.assertEquals
import org.junit.jupiter.api.Assertions.assertFalse
import org.junit.jupiter.api.Assertions.assertTrue
import org.junit.jupiter.api.Test
import org.junit.jupiter.api.io.TempDir
import cn.sparkon.tutti.ui.files.FileEditorDraftStore
import cn.sparkon.tutti.ui.session.ThreadMediaCache
import sh.kettu.kit.model.Attachment
import sh.kettu.kit.model.DeviceCache
import sh.kettu.kit.model.DraftStore
import sh.kettu.kit.model.NewSessionDraftFile
import sh.kettu.kit.model.NewSessionDraftStore
import sh.kettu.kit.model.SessionDraft
import java.io.File

class LocalCacheStorageTest {

    private fun writeFile(dir: File, relative: String, size: Int, lastModifiedMs: Long): File =
        File(dir, relative).apply {
            parentFile?.mkdirs()
            writeBytes(ByteArray(size) { 1 })
            setLastModified(lastModifiedMs)
        }

    @Test
    fun `measureAllLocalStorageBytes covers every cache bucket without double-counting and excludes theme sounds`(@TempDir tempDir: File) {
        val cacheDir = File(tempDir, "cache").apply { mkdirs() }
        val nowMs = 2_000_000_000_000L

        writeFile(cacheDir, "kettu_device_cache/host1.json", 111, nowMs)
        val mediaStore = ThreadMediaCache.forCacheDir(cacheDir)
        mediaStore.write(
            key = mediaStore.buildBlobKey("audio", "h1", "s1", "b1"),
            preferredName = "voice.m4a",
            mimeType = "audio/mp4",
            fallbackExt = "m4a",
            bytes = ByteArray(222) { 2 },
            nowMs = nowMs,
        )
        writeFile(cacheDir, "artifacts/a1/index.html", 333, nowMs)
        writeFile(cacheDir, "image_cache/img.0", 400, nowMs)
        writeFile(cacheDir, "favicons/example.png", 44, nowMs)

        // Downloads bucket: remote-media + bot-space + kettu-dl-cache + kettu-dl-<uuid>.
        writeFile(cacheDir, "remote-media/kettu-dl-cache/entries/k1/photo.png", 500, nowMs)
        writeFile(cacheDir, "bot-space/kettu-dl-cache/entries/k2/spec.pdf", 600, nowMs)
        writeFile(cacheDir, "kettu-dl-cache/entries/k3/archive.tar", 700, nowMs)
        writeFile(cacheDir, "kettu-dl-1234/readme.txt", 80, nowMs)

        // Temp bucket: exports, bot_exports, shared-exports, shared-images, shared-in, reports, camera-captures, kettu-zip-*.
        writeFile(cacheDir, "exports/doc.pdf", 101, nowMs)
        writeFile(cacheDir, "bot_exports/backup.zip", 102, nowMs)
        writeFile(cacheDir, "shared-exports/thread.md", 103, nowMs)
        writeFile(cacheDir, "shared-images/u1/Image.png", 104, nowMs)
        writeFile(cacheDir, "shared-in/u2/photo.jpg", 105, nowMs)
        writeFile(cacheDir, "reports/diag.zip", 106, nowMs)
        writeFile(cacheDir, "camera-captures/u3/IMG_1.jpg", 107, nowMs)
        writeFile(cacheDir, "kettu-zip-abcd/files.zip", 108, nowMs)

        // Preserved updates bucket (shown on its own row and included in total).
        writeFile(cacheDir, "updates/Kettu-0.0.99.apk", 4096, nowMs)

        // Excluded directories: active notification theme sounds and unknown WebView/system caches.
        writeFile(cacheDir, "theme_sounds/kettu-theme-bot-abc123.wav", 9999, nowMs)
        writeFile(cacheDir, "org.chromium.android_webview/cache.bin", 8888, nowMs)

        val buckets = measureAllLocalStorageBytes(cacheDir)

        assertEquals(111L, buckets[CACHE_BUCKET_SESSIONS])
        assertEquals(222L, buckets[CACHE_BUCKET_MEDIA])
        assertEquals(333L, buckets[CACHE_BUCKET_ARTIFACTS])
        assertEquals(444L, buckets[CACHE_BUCKET_FAVICONS])
        assertEquals(500L + 600L + 700L + 80L, buckets[CACHE_BUCKET_DOWNLOADS])
        assertEquals(101L + 102L + 103L + 104L + 105L + 106L + 107L + 108L, buckets[CACHE_BUCKET_TEMP])
        assertEquals(4096L, buckets[CACHE_BUCKET_UPDATES])
        assertEquals(
            111L + 222L + 333L + 444L + 1880L + 836L + 4096L,
            buckets.values.sum(),
            "Total storage must equal exact sum of displayed rows and exclude theme_sounds/unknown dirs",
        )
    }

    @Test
    fun `clearLocalCaches protects active downloads, recent temp files, draft-referenced attachments, updates, and theme sounds`(@TempDir tempDir: File) {
        val cacheDir = File(tempDir, "cache").apply { mkdirs() }
        val deviceCache = DeviceCache(File(cacheDir, "kettu_device_cache"))
        val editorDrafts = FileEditorDraftStore(File(tempDir, "file-editor-drafts"))
        val newSessionDrafts = NewSessionDraftStore(File(tempDir, "new-session"))
        val sessionDrafts = DraftStore(File(tempDir, "drafts"))

        val nowMs = 2_000_000_000_000L
        val oldMs = nowMs - LOCAL_CACHE_TEMP_MIN_AGE_MS - 60_000L
        val recentMs = nowMs - 10L * 60L * 1000L

        // Sessions, media, artifacts, favicons.
        val sessionFile = writeFile(cacheDir, "kettu_device_cache/s.json", 50, recentMs)
        val artifactFile = writeFile(cacheDir, "artifacts/page.html", 60, recentMs)
        val faviconFile = writeFile(cacheDir, "favicons/icon.png", 70, recentMs)
        val mediaFile = ThreadMediaCache.forCacheDir(cacheDir).write(
            key = ThreadMediaCache.forCacheDir(cacheDir).buildBlobKey("video", "h1", "s1", "b1"),
            preferredName = "clip.mp4",
            mimeType = "video/mp4",
            fallbackExt = "mp4",
            bytes = ByteArray(80) { 3 },
            nowMs = recentMs,
        )

        // Downloads: completed files (even recent) + stale .part are cleared; recent .part is preserved.
        val remoteMediaCompleted = writeFile(cacheDir, "remote-media/kettu-dl-cache/entries/k1/a.png", 120, recentMs)
        val botSpaceCompleted = writeFile(cacheDir, "bot-space/kettu-dl-cache/entries/k2/b.pdf", 130, recentMs)
        val dlCacheCompleted = writeFile(cacheDir, "kettu-dl-cache/entries/k3/c.bin", 140, recentMs)
        val dlCacheIndex = writeFile(cacheDir, "kettu-dl-cache/index.json", 40, recentMs)
        val dlActivePart = writeFile(cacheDir, "kettu-dl-cache/staging/dl-active.part", 250, recentMs)
        val dlStalePart = writeFile(cacheDir, "kettu-dl-cache/staging/dl-stale.part", 260, oldMs)
        val dlLooseCompleted = writeFile(cacheDir, "kettu-dl-999/file.txt", 90, recentMs)
        val dlLooseActivePart = writeFile(cacheDir, "kettu-dl-888/downloading.bin.part", 95, recentMs)

        // Temp: >1h unreferenced files are cleared; <1h files and draft-referenced files (even >1h) survive.
        val oldExport = writeFile(cacheDir, "exports/old.html", 100, oldMs)
        val recentExport = writeFile(cacheDir, "exports/writing.pdf", 110, recentMs)
        val oldBotExport = writeFile(cacheDir, "bot_exports/old.zip", 120, oldMs)
        val oldSharedExport = writeFile(cacheDir, "shared-exports/old.md", 130, oldMs)
        val oldSharedImage = writeFile(cacheDir, "shared-images/u1/Image.png", 140, oldMs)
        val oldReport = writeFile(cacheDir, "reports/old.zip", 150, oldMs)
        val oldZip = writeFile(cacheDir, "kettu-zip-old/archive.zip", 160, oldMs)
        val recentZip = writeFile(cacheDir, "kettu-zip-new/archive.zip", 170, recentMs)
        val oldCamera = writeFile(cacheDir, "camera-captures/c1/IMG_old.jpg", 180, oldMs)
        val recentCamera = writeFile(cacheDir, "camera-captures/c2/IMG_now.jpg", 190, recentMs)
        val oldAbandonedShare = writeFile(cacheDir, "shared-in/s1/abandoned.png", 200, oldMs)
        val recentPendingShare = writeFile(cacheDir, "shared-in/s2/pending.png", 210, recentMs)
        val oldNewSessionDraftShare = writeFile(cacheDir, "shared-in/s3/kept-by-new-session-draft.png", 220, oldMs)
        val oldSessionDraftFile = writeFile(cacheDir, "shared-in/s4/kept-by-session-draft.png", 230, oldMs)

        newSessionDrafts.edit("draft-1") { draft ->
            draft.copy(
                files = listOf(
                    NewSessionDraftFile(
                        attachment = Attachment(id = "att-1", type = "image", name = "kept.png", size = 220),
                        path = oldNewSessionDraftShare.path,
                    ),
                ),
            )
        }
        sessionDrafts.save("h1", "s1", SessionDraft(files = listOf(oldSessionDraftFile.path)))

        val protectedPaths = newSessionDrafts.referencedFilePaths() + sessionDrafts.referencedFilePaths()
        assertTrue(oldNewSessionDraftShare.path in protectedPaths)
        assertTrue(oldSessionDraftFile.path in protectedPaths)

        // Updates & theme sounds & unknown system dir must always survive.
        val updateApk = writeFile(cacheDir, "updates/Kettu-0.0.99.apk", 4096, oldMs)
        val themeSound = writeFile(cacheDir, "theme_sounds/kettu-theme-bot-abc.wav", 1024, oldMs)
        val webViewCache = writeFile(cacheDir, "org.chromium.android_webview/data.bin", 512, oldMs)

        val clearAllResult = clearLocalCaches(
            kind = "all",
            cacheDir = cacheDir,
            deviceCache = deviceCache,
            fileEditorDrafts = editorDrafts,
            protectedPaths = protectedPaths,
            nowMs = nowMs,
        )
        assertTrue(clearAllResult.keptInUseFiles, "Clear all must report kept files when recent/active/draft files remain")

        // Cleared caches:
        assertFalse(sessionFile.exists())
        assertFalse(artifactFile.exists())
        assertFalse(faviconFile.exists())
        assertFalse(mediaFile.exists())
        assertFalse(remoteMediaCompleted.exists())
        assertFalse(botSpaceCompleted.exists())
        assertFalse(dlCacheCompleted.exists())
        assertFalse(dlCacheIndex.exists())
        assertFalse(dlStalePart.exists())
        assertFalse(dlLooseCompleted.exists())
        assertFalse(oldExport.exists())
        assertFalse(oldBotExport.exists())
        assertFalse(oldSharedExport.exists())
        assertFalse(oldSharedImage.exists())
        assertFalse(oldReport.exists())
        assertFalse(oldZip.exists())
        assertFalse(File(cacheDir, "kettu-zip-old").exists(), "Empty zip folder should be removed")
        assertFalse(oldCamera.exists())
        assertFalse(oldAbandonedShare.exists())

        // Protected / in-use files preserved:
        assertTrue(dlActivePart.exists(), "In-progress download .part must be kept")
        assertTrue(dlLooseActivePart.exists(), "In-progress loose download .part must be kept")
        assertTrue(recentExport.exists(), "Recent export must be kept")
        assertTrue(recentZip.exists(), "Recent zip export must be kept")
        assertTrue(recentCamera.exists(), "Recent camera capture must be kept")
        assertTrue(recentPendingShare.exists(), "Recent pending shared-in file must be kept")
        assertTrue(oldNewSessionDraftShare.exists(), "NewSessionDraft referenced file must be kept even when old")
        assertTrue(oldSessionDraftFile.exists(), "SessionDraft referenced file must be kept even when old")
        assertTrue(updateApk.exists(), "Pending update APK must be kept")
        assertTrue(themeSound.exists(), "Staged theme notification sound must be kept")
        assertTrue(webViewCache.exists(), "Unknown system/WebView cache must be kept")

        // Post-clear bucket sizes reflect only what actually remains on disk.
        val after = measureAllLocalStorageBytes(cacheDir)
        assertEquals(0L, after[CACHE_BUCKET_SESSIONS])
        assertEquals(0L, after[CACHE_BUCKET_MEDIA])
        assertEquals(0L, after[CACHE_BUCKET_ARTIFACTS])
        assertEquals(0L, after[CACHE_BUCKET_FAVICONS])
        assertEquals(250L + 95L, after[CACHE_BUCKET_DOWNLOADS])
        assertEquals(110L + 170L + 190L + 210L + 220L + 230L, after[CACHE_BUCKET_TEMP])
        assertEquals(4096L, after[CACHE_BUCKET_UPDATES])
    }

    @Test
    fun `clearing individual downloads or temp bucket leaves other buckets intact`(@TempDir tempDir: File) {
        val cacheDir = File(tempDir, "cache").apply { mkdirs() }
        val deviceCache = DeviceCache(File(cacheDir, "kettu_device_cache"))
        val editorDrafts = FileEditorDraftStore(File(tempDir, "file-editor-drafts"))
        val nowMs = 2_000_000_000_000L
        val oldMs = nowMs - LOCAL_CACHE_TEMP_MIN_AGE_MS - 60_000L

        val downloadFile = writeFile(cacheDir, "remote-media/item.png", 300, oldMs)
        val tempFile = writeFile(cacheDir, "exports/old.html", 400, oldMs)
        val artifactFile = writeFile(cacheDir, "artifacts/doc.html", 500, oldMs)

        val downloadClear = clearLocalCaches(CACHE_BUCKET_DOWNLOADS, cacheDir, deviceCache, editorDrafts, nowMs = nowMs)
        assertFalse(downloadClear.keptInUseFiles)
        assertFalse(downloadFile.exists())
        assertTrue(tempFile.exists())
        assertTrue(artifactFile.exists())

        val tempClear = clearLocalCaches(CACHE_BUCKET_TEMP, cacheDir, deviceCache, editorDrafts, nowMs = nowMs)
        assertFalse(tempClear.keptInUseFiles)
        assertFalse(tempFile.exists())
        assertTrue(artifactFile.exists())
    }

    @Test
    fun `clearLocalCaches reports keptInUseFiles accurately for all removed, age-kept, draft-kept, and Clear all`(@TempDir tempDir: File) {
        val prevLocale = KettuStrings.currentLocale
        try {
            val nowMs = 2_000_000_000_000L
            val oldMs = nowMs - LOCAL_CACHE_TEMP_MIN_AGE_MS - 60_000L
            val recentMs = nowMs - 5L * 60L * 1000L

            // 1. All clearable files removed; updates and theme_sounds never count as kept.
            val dirAllRemoved = File(tempDir, "all-removed").apply { mkdirs() }
            val deviceCache1 = DeviceCache(File(dirAllRemoved, "kettu_device_cache"))
            val editorDrafts1 = FileEditorDraftStore(File(tempDir, "drafts-1"))
            writeFile(dirAllRemoved, "remote-media/photo.png", 200, recentMs)
            writeFile(dirAllRemoved, "exports/old.html", 200, oldMs)
            writeFile(dirAllRemoved, "updates/Kettu-9.9.9.apk", 2048, oldMs)
            writeFile(dirAllRemoved, "theme_sounds/kettu-theme-bot-a.wav", 512, oldMs)

            val tempRemoved = clearLocalCaches(CACHE_BUCKET_TEMP, dirAllRemoved, deviceCache1, editorDrafts1, nowMs = nowMs)
            assertFalse(tempRemoved.keptInUseFiles)
            KettuStrings.currentLocale = "en"
            assertEquals("Cleared", clearCacheToastMessage(tempRemoved))
            KettuStrings.currentLocale = "zh-Hans"
            assertEquals("已清除", clearCacheToastMessage(tempRemoved))

            val allRemoved = clearLocalCaches("all", dirAllRemoved, deviceCache1, editorDrafts1, nowMs = nowMs)
            assertFalse(allRemoved.keptInUseFiles, "Updates and theme_sounds must not count as kept files")
            KettuStrings.currentLocale = "en"
            assertEquals("Cleared", clearCacheToastMessage(allRemoved))

            // 2. Some kept because of age (recent temp file + active download .part).
            val dirAgeKept = File(tempDir, "age-kept").apply { mkdirs() }
            val deviceCache2 = DeviceCache(File(dirAgeKept, "kettu_device_cache"))
            val editorDrafts2 = FileEditorDraftStore(File(tempDir, "drafts-2"))
            writeFile(dirAgeKept, "exports/recent.pdf", 300, recentMs)
            writeFile(dirAgeKept, "kettu-dl-cache/staging/dl-1.part", 400, recentMs)

            val tempAgeKept = clearLocalCaches(CACHE_BUCKET_TEMP, dirAgeKept, deviceCache2, editorDrafts2, nowMs = nowMs)
            assertTrue(tempAgeKept.keptInUseFiles)
            KettuStrings.currentLocale = "en"
            assertEquals(
                "Cleared. Files used in the last hour or by a draft were kept.",
                clearCacheToastMessage(tempAgeKept),
            )
            KettuStrings.currentLocale = "zh-Hans"
            assertEquals(
                "已清除。最近 1 小时内使用过或草稿引用的文件已保留。",
                clearCacheToastMessage(tempAgeKept),
            )

            val downloadsAgeKept = clearLocalCaches(CACHE_BUCKET_DOWNLOADS, dirAgeKept, deviceCache2, editorDrafts2, nowMs = nowMs)
            assertTrue(downloadsAgeKept.keptInUseFiles)

            val allAgeKept = clearLocalCaches("all", dirAgeKept, deviceCache2, editorDrafts2, nowMs = nowMs)
            assertTrue(allAgeKept.keptInUseFiles)

            // 3. Some kept because of a draft reference (even when older than 1 hour).
            val dirDraftKept = File(tempDir, "draft-kept").apply { mkdirs() }
            val deviceCache3 = DeviceCache(File(dirDraftKept, "kettu_device_cache"))
            val editorDrafts3 = FileEditorDraftStore(File(tempDir, "drafts-3"))
            val draftFile = writeFile(dirDraftKept, "shared-in/s1/attached.png", 350, oldMs)

            val tempDraftKept = clearLocalCaches(
                kind = CACHE_BUCKET_TEMP,
                cacheDir = dirDraftKept,
                deviceCache = deviceCache3,
                fileEditorDrafts = editorDrafts3,
                protectedPaths = setOf(draftFile.path),
                nowMs = nowMs,
            )
            assertTrue(tempDraftKept.keptInUseFiles)
            assertTrue(draftFile.exists())

            val allDraftKept = clearLocalCaches(
                kind = "all",
                cacheDir = dirDraftKept,
                deviceCache = deviceCache3,
                fileEditorDrafts = editorDrafts3,
                protectedPaths = setOf(draftFile.path),
                nowMs = nowMs,
            )
            assertTrue(allDraftKept.keptInUseFiles)
            assertTrue(draftFile.exists())
        } finally {
            KettuStrings.currentLocale = prevLocale
        }
    }
}
