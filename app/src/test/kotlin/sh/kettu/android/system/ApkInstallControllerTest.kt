package cn.sparkon.tutti.system

import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.ExperimentalCoroutinesApi
import kotlinx.coroutines.test.StandardTestDispatcher
import kotlinx.coroutines.test.TestScope
import kotlinx.coroutines.test.UnconfinedTestDispatcher
import kotlinx.coroutines.test.advanceUntilIdle
import kotlinx.coroutines.test.runTest
import org.junit.jupiter.api.Assertions.assertEquals
import org.junit.jupiter.api.Assertions.assertFalse
import org.junit.jupiter.api.Assertions.assertInstanceOf
import org.junit.jupiter.api.Assertions.assertNotNull
import org.junit.jupiter.api.Assertions.assertNull
import org.junit.jupiter.api.Assertions.assertTrue
import org.junit.jupiter.api.Test
import org.junit.jupiter.api.io.TempDir
import java.io.File
import java.io.FileOutputStream
import java.nio.file.Files
import java.nio.file.Path
import java.util.concurrent.atomic.AtomicBoolean
import java.util.concurrent.atomic.AtomicInteger
import java.util.concurrent.atomic.AtomicLong
import java.util.zip.ZipEntry
import java.util.zip.ZipOutputStream

@OptIn(ExperimentalCoroutinesApi::class)
class ApkInstallControllerTest {

    // --- 1. APK filename & MIME detection ---

    @Test
    fun `isApkFile detects valid apk filenames and mime types while rejecting non-apk files`() {
        assertTrue(ApkInstaller.isApkFileName("app-debug.apk"))
        assertTrue(ApkInstaller.isApkFileName("app/build/outputs/apk/release/APP-RELEASE.APK"))
        assertTrue(ApkInstaller.isApkFileName("""C:\builds\demo.apk"""))
        assertTrue(ApkInstaller.isApkFile("artifact.bin", "application/vnd.android.package-archive"))
        assertTrue(ApkInstaller.isApkFile("artifact.bin", "APPLICATION/VND.ANDROID.PACKAGE-ARCHIVE; charset=binary"))

        assertFalse(ApkInstaller.isApkFileName(null))
        assertFalse(ApkInstaller.isApkFileName(""))
        assertFalse(ApkInstaller.isApkFileName(".apk"))
        assertFalse(ApkInstaller.isApkFileName("folder/app.apk/"))
        assertFalse(ApkInstaller.isApkFileName("app-release.apks"))
        assertFalse(ApkInstaller.isApkFileName("app-release.aab"))
        assertFalse(ApkInstaller.isApkFileName("app-debug.apk.bak"))
        assertFalse(ApkInstaller.isApkFileName("archive.zip"))
        assertFalse(ApkInstaller.isApkFile("report.pdf", "application/pdf"))
        assertFalse(ApkInstaller.isApkFile("notes.txt", "application/octet-stream"))
    }

    // --- 2. Security path boundary & APK archive integrity validation ---

    @Test
    fun `validateApkFile accepts valid apk inside cache root and nested cache subdirectories`(@TempDir tempDir: Path) {
        val cacheDir = tempDir.resolve("cache").toFile().apply { mkdirs() }
        val nestedDir = File(cacheDir, "kettu-dl-cache/entries/deadbeef").apply { mkdirs() }
        val apk = createValidApk(File(nestedDir, "app-debug.apk"))

        val result = ApkInstaller.validateApkFile(
            file = apk,
            allowedRoots = listOf(cacheDir),
            mimeType = "application/octet-stream",
            requireApkArchive = true,
        )

        val valid = assertInstanceOf(ApkValidationResult.Valid::class.java, result)
        assertEquals(apk.canonicalFile, valid.canonicalFile)
        assertTrue(valid.sizeBytes > 0L)
    }

    @Test
    fun `validateApkFile rejects paths outside cache root, traversal, sibling prefix, and symlink escape`(@TempDir tempDir: Path) {
        val cacheDir = tempDir.resolve("cache").toFile().apply { mkdirs() }
        val siblingPrefixDir = tempDir.resolve("cache-evil").toFile().apply { mkdirs() }
        val outsideDir = tempDir.resolve("outside").toFile().apply { mkdirs() }

        val outsideApk = createValidApk(File(outsideDir, "outside.apk"))
        val siblingApk = createValidApk(File(siblingPrefixDir, "sibling.apk"))
        val traversalApk = File(cacheDir, "../outside/outside.apk")

        // Outside root
        val outsideResult = ApkInstaller.validateApkFile(outsideApk, listOf(cacheDir))
        assertEquals(
            ApkInstallFailureReason.UNSAFE_PATH,
            assertInstanceOf(ApkValidationResult.Invalid::class.java, outsideResult).reason,
        )

        // Sibling directory with matching string prefix ("cache" vs "cache-evil")
        val siblingResult = ApkInstaller.validateApkFile(siblingApk, listOf(cacheDir))
        assertEquals(
            ApkInstallFailureReason.UNSAFE_PATH,
            assertInstanceOf(ApkValidationResult.Invalid::class.java, siblingResult).reason,
        )

        // Relative ".." traversal out of cacheDir
        val traversalResult = ApkInstaller.validateApkFile(traversalApk, listOf(cacheDir))
        assertEquals(
            ApkInstallFailureReason.UNSAFE_PATH,
            assertInstanceOf(ApkValidationResult.Invalid::class.java, traversalResult).reason,
        )

        // Symlink inside cacheDir pointing to a valid APK outside cacheDir
        val symlinkPath = cacheDir.toPath().resolve("escaped.apk")
        Files.createSymbolicLink(symlinkPath, outsideApk.toPath())
        val symlinkResult = ApkInstaller.validateApkFile(symlinkPath.toFile(), listOf(cacheDir))
        assertEquals(
            ApkInstallFailureReason.UNSAFE_PATH,
            assertInstanceOf(ApkValidationResult.Invalid::class.java, symlinkResult).reason,
        )

        // Root directory itself or empty allowedRoots
        val rootSelfResult = ApkInstaller.validateApkFile(cacheDir, listOf(cacheDir))
        assertEquals(
            ApkInstallFailureReason.UNSAFE_PATH,
            assertInstanceOf(ApkValidationResult.Invalid::class.java, rootSelfResult).reason,
        )
        val emptyRootsResult = ApkInstaller.validateApkFile(outsideApk, emptyList())
        assertEquals(
            ApkInstallFailureReason.UNSAFE_PATH,
            assertInstanceOf(ApkValidationResult.Invalid::class.java, emptyRootsResult).reason,
        )
    }

    @Test
    fun `validateApkFile rejects missing, empty, non-zip, manifestless, truncated, and non-apk files`(@TempDir tempDir: Path) {
        val cacheDir = tempDir.resolve("cache").toFile().apply { mkdirs() }

        // Missing file
        val missing = File(cacheDir, "missing.apk")
        assertEquals(
            ApkInstallFailureReason.FILE_MISSING,
            assertInstanceOf(
                ApkValidationResult.Invalid::class.java,
                ApkInstaller.validateApkFile(missing, listOf(cacheDir)),
            ).reason,
        )

        // Empty 0-byte APK
        val emptyApk = File(cacheDir, "empty.apk").apply { writeBytes(ByteArray(0)) }
        assertEquals(
            ApkInstallFailureReason.INVALID_APK,
            assertInstanceOf(
                ApkValidationResult.Invalid::class.java,
                ApkInstaller.validateApkFile(emptyApk, listOf(cacheDir)),
            ).reason,
        )

        // HTML / plain text disguised as APK
        val htmlApk = File(cacheDir, "not-an-apk.apk").apply { writeText("<html>502 Bad Gateway</html>") }
        assertEquals(
            ApkInstallFailureReason.INVALID_APK,
            assertInstanceOf(
                ApkValidationResult.Invalid::class.java,
                ApkInstaller.validateApkFile(htmlApk, listOf(cacheDir)),
            ).reason,
        )

        // Valid ZIP missing AndroidManifest.xml
        val noManifestZip = createZip(File(cacheDir, "no-manifest.apk"), mapOf("classes.dex" to byteArrayOf(1, 2, 3)))
        assertEquals(
            ApkInstallFailureReason.INVALID_APK,
            assertInstanceOf(
                ApkValidationResult.Invalid::class.java,
                ApkInstaller.validateApkFile(noManifestZip, listOf(cacheDir)),
            ).reason,
        )

        // Valid ZIP where AndroidManifest.xml is a directory entry rather than a file
        val dirManifestZip = createZipWithDirEntry(File(cacheDir, "dir-manifest.apk"), "AndroidManifest.xml/")
        assertEquals(
            ApkInstallFailureReason.INVALID_APK,
            assertInstanceOf(
                ApkValidationResult.Invalid::class.java,
                ApkInstaller.validateApkFile(dirManifestZip, listOf(cacheDir)),
            ).reason,
        )

        // Truncated APK archive (valid PK header but cut off before central directory)
        val validBytes = createValidApk(File(cacheDir, "source.apk")).readBytes()
        val truncatedApk = File(cacheDir, "truncated.apk").apply { writeBytes(validBytes.copyOf(16)) }
        assertEquals(
            ApkInstallFailureReason.INVALID_APK,
            assertInstanceOf(
                ApkValidationResult.Invalid::class.java,
                ApkInstaller.validateApkFile(truncatedApk, listOf(cacheDir)),
            ).reason,
        )

        // Non-APK extension with generic MIME is rejected even if archive contains AndroidManifest.xml
        val renamedZip = createValidApk(File(cacheDir, "archive.zip"))
        assertEquals(
            ApkInstallFailureReason.INVALID_APK,
            assertInstanceOf(
                ApkValidationResult.Invalid::class.java,
                ApkInstaller.validateApkFile(renamedZip, listOf(cacheDir), mimeType = "application/zip"),
            ).reason,
        )

        // Extensionless file with genuine APK MIME and valid APK archive is accepted
        val mimeOnlyApk = createValidApk(File(cacheDir, "build-artifact"))
        assertInstanceOf(
            ApkValidationResult.Valid::class.java,
            ApkInstaller.validateApkFile(mimeOnlyApk, listOf(cacheDir), mimeType = ApkInstaller.APK_MIME_TYPE),
        )
    }

    // --- 3. Controller state machine, permission guidance & resume flow ---

    @Test
    fun `presentDownloadedApk awaits explicit user action and supports both install and share`(@TempDir tempDir: Path) = runTest {
        val cacheDir = tempDir.resolve("cache").toFile().apply { mkdirs() }
        val apk = createValidApk(File(cacheDir, "app-debug.apk"))
        val launchedFiles = mutableListOf<File>()
        val sharedFiles = mutableListOf<Pair<File, String>>()
        val controller = createController(
            scope = this,
            cacheDir = cacheDir,
            canInstall = { true },
            onLaunch = { file, _, _ ->
                launchedFiles.add(file)
                ApkLaunchResult.Launched
            },
            onShare = { file, mime ->
                sharedFiles.add(file to mime)
                Result.success(Unit)
            },
        )

        // Presenting a downloaded APK never auto-launches the installer.
        controller.presentDownloadedApk(apk, displayName = "app-debug.apk")
        advanceUntilIdle()

        val ready = assertInstanceOf(ApkInstallState.ReadyAction::class.java, controller.state.value)
        assertEquals("app-debug.apk", ready.displayName)
        assertEquals(apk.canonicalFile, ready.apkFile)
        assertTrue(launchedFiles.isEmpty())

        // User chooses Share -> invokes share sheet and closes dialog.
        controller.shareCurrent()
        assertEquals(ApkInstallState.Idle, controller.state.value)
        assertEquals(1, sharedFiles.size)
        assertEquals(apk.canonicalFile, sharedFiles[0].first)
        assertEquals(ApkInstaller.APK_MIME_TYPE, sharedFiles[0].second)
        assertTrue(launchedFiles.isEmpty())

        // User chooses Install app -> launches system installer and returns to Idle.
        controller.presentDownloadedApk(apk, displayName = "app-debug.apk")
        advanceUntilIdle()
        controller.installCurrent()
        advanceUntilIdle()

        assertEquals(ApkInstallState.Idle, controller.state.value)
        assertEquals(listOf(apk.canonicalFile), launchedFiles)
    }

    @Test
    fun `requestInstall guides to unknown-sources settings and resumes installation on return without re-download`(@TempDir tempDir: Path) = runTest {
        val cacheDir = tempDir.resolve("cache").toFile().apply { mkdirs() }
        val apk = createValidApk(File(cacheDir, "app-debug.apk"))
        val store = InMemoryPendingApkInstallStore()
        val hasPermission = AtomicBoolean(false)
        val settingsOpened = AtomicInteger(0)
        val launchedFiles = mutableListOf<File>()

        val controller = createController(
            scope = this,
            cacheDir = cacheDir,
            store = store,
            canInstall = { hasPermission.get() },
            onOpenSettings = {
                settingsOpened.incrementAndGet()
                Result.success(Unit)
            },
            onLaunch = { file, _, _ ->
                launchedFiles.add(file)
                ApkLaunchResult.Launched
            },
        )

        // Step 1: User taps Install app while unknown-sources permission is denied.
        controller.requestInstall(apk, displayName = "app-debug.apk")
        advanceUntilIdle()

        val needsPerm = assertInstanceOf(ApkInstallState.NeedsInstallPermission::class.java, controller.state.value)
        assertEquals(apk.canonicalFile, needsPerm.apkFile)
        assertTrue(launchedFiles.isEmpty())
        // Persisted only after user taps Open Settings, avoiding phantom cold-start dialogs.
        assertNull(store.read())

        // Step 2: User taps Open Settings.
        controller.openPermissionSettings()
        assertEquals(1, settingsOpened.get())
        assertNotNull(store.read())
        assertEquals(apk.canonicalFile.path, store.read()!!.filePath)

        // Step 3: User returns without toggling permission -> stays on NeedsInstallPermission.
        controller.onActivityResumed()
        advanceUntilIdle()
        assertInstanceOf(ApkInstallState.NeedsInstallPermission::class.java, controller.state.value)
        assertTrue(launchedFiles.isEmpty())

        // Step 4: User grants permission in Settings and returns -> launches installer once & clears store.
        hasPermission.set(true)
        controller.onActivityResumed()
        advanceUntilIdle()

        assertEquals(ApkInstallState.Idle, controller.state.value)
        assertEquals(listOf(apk.canonicalFile), launchedFiles)
        assertNull(store.read())

        // Subsequent onActivityResumed is a no-op.
        controller.onActivityResumed()
        advanceUntilIdle()
        assertEquals(1, launchedFiles.size)
    }

    @Test
    fun `rapid duplicate onActivityResumed calls launch installer only once`(@TempDir tempDir: Path) = runTest {
        val cacheDir = tempDir.resolve("cache").toFile().apply { mkdirs() }
        val apk = createValidApk(File(cacheDir, "app-debug.apk"))
        val hasPermission = AtomicBoolean(false)
        val launchCount = AtomicInteger(0)
        val gate = CompletableDeferred<Unit>()
        val ioDispatcher = StandardTestDispatcher(testScheduler)

        val controller = ApkInstallController(
            scope = this,
            allowedRootsProvider = { listOf(cacheDir) },
            store = InMemoryPendingApkInstallStore(),
            canInstallPackages = { hasPermission.get() },
            openPermissionSettingsAction = { Result.success(Unit) },
            launchInstallerAction = { _, _, _ ->
                launchCount.incrementAndGet()
                ApkLaunchResult.Launched
            },
            shareFileAction = { _, _ -> Result.success(Unit) },
            validateApkAction = { file, roots, mime ->
                if (hasPermission.get()) {
                    gate.complete(Unit)
                }
                ApkInstaller.validateApkFile(file, roots, mimeType = mime, requireApkArchive = true)
            },
            ioDispatcher = ioDispatcher,
        )

        controller.requestInstall(apk)
        advanceUntilIdle()
        assertInstanceOf(ApkInstallState.NeedsInstallPermission::class.java, controller.state.value)

        hasPermission.set(true)
        // Fire two resume events back-to-back before the IO coroutine executes.
        controller.onActivityResumed()
        controller.onActivityResumed()
        advanceUntilIdle()

        assertEquals(1, launchCount.get())
        assertEquals(ApkInstallState.Idle, controller.state.value)
    }

    @Test
    fun `pending install survives Android 11+ process restart after granting unknown-sources permission`(@TempDir tempDir: Path) = runTest {
        val cacheDir = tempDir.resolve("cache").toFile().apply { mkdirs() }
        val apk = createValidApk(File(cacheDir, "app-release.apk"))
        val store = InMemoryPendingApkInstallStore()
        val nowMs = AtomicLong(1_000_000L)
        val launchedFiles = mutableListOf<File>()

        // Process 1: user taps Install app -> Open Settings.
        val firstProcess = createController(
            scope = this,
            cacheDir = cacheDir,
            store = store,
            canInstall = { false },
            clockMs = { nowMs.get() },
        )
        firstProcess.requestInstall(apk, displayName = "app-release.apk")
        advanceUntilIdle()
        firstProcess.openPermissionSettings()
        assertNotNull(store.read())

        // Process 2 (fresh instance after Android kills & restarts process on permission toggle):
        nowMs.addAndGet(10_000L)
        val restartedProcess = createController(
            scope = this,
            cacheDir = cacheDir,
            store = store,
            canInstall = { true },
            onLaunch = { file, _, _ ->
                launchedFiles.add(file)
                ApkLaunchResult.Launched
            },
            clockMs = { nowMs.get() },
        )

        // Does not launch in init before Activity resumes.
        advanceUntilIdle()
        assertTrue(launchedFiles.isEmpty())

        // MainActivity.onResume() triggers automatic continuation with zero re-download.
        restartedProcess.onActivityResumed()
        advanceUntilIdle()
        assertEquals(listOf(apk.canonicalFile), launchedFiles)
        assertEquals(ApkInstallState.Idle, restartedProcess.state.value)
        assertNull(store.read())
    }

    @Test
    fun `cold start ignores expired or out-of-bounds persisted pending installs`(@TempDir tempDir: Path) = runTest {
        val cacheDir = tempDir.resolve("cache").toFile().apply { mkdirs() }
        val outsideDir = tempDir.resolve("outside").toFile().apply { mkdirs() }
        val validApk = createValidApk(File(cacheDir, "app.apk"))
        val outsideApk = createValidApk(File(outsideDir, "evil.apk"))
        val launchCount = AtomicInteger(0)

        // Expired record (> 15 min)
        val expiredStore = InMemoryPendingApkInstallStore().apply {
            write(
                PersistedPendingApkInstall(
                    filePath = validApk.canonicalPath,
                    displayName = "app.apk",
                    createdAtMs = 1_000L,
                ),
            )
        }
        val expiredController = createController(
            scope = this,
            cacheDir = cacheDir,
            store = expiredStore,
            canInstall = { true },
            onLaunch = { _, _, _ ->
                launchCount.incrementAndGet()
                ApkLaunchResult.Launched
            },
            clockMs = { 1_000L + ApkInstallController.PENDING_INSTALL_TTL_MS + 1L },
        )
        expiredController.onActivityResumed()
        advanceUntilIdle()
        assertEquals(0, launchCount.get())
        assertNull(expiredStore.read())

        // Tampered record pointing outside cacheDir
        val tamperedStore = InMemoryPendingApkInstallStore().apply {
            write(
                PersistedPendingApkInstall(
                    filePath = outsideApk.canonicalPath,
                    displayName = "evil.apk",
                    createdAtMs = 10_000L,
                ),
            )
        }
        val tamperedController = createController(
            scope = this,
            cacheDir = cacheDir,
            store = tamperedStore,
            canInstall = { true },
            onLaunch = { _, _, _ ->
                launchCount.incrementAndGet()
                ApkLaunchResult.Launched
            },
            clockMs = { 15_000L },
        )
        tamperedController.onActivityResumed()
        advanceUntilIdle()
        assertEquals(0, launchCount.get())
        assertEquals(ApkInstallState.Idle, tamperedController.state.value)
        assertNull(tamperedStore.read())
    }

    @Test
    fun `missing file while returning from settings reports FILE_MISSING cleanly`(@TempDir tempDir: Path) = runTest {
        val cacheDir = tempDir.resolve("cache").toFile().apply { mkdirs() }
        val apk = createValidApk(File(cacheDir, "app-debug.apk"))
        val store = InMemoryPendingApkInstallStore()
        val hasPermission = AtomicBoolean(false)
        val launchCount = AtomicInteger(0)

        val controller = createController(
            scope = this,
            cacheDir = cacheDir,
            store = store,
            canInstall = { hasPermission.get() },
            onLaunch = { _, _, _ ->
                launchCount.incrementAndGet()
                ApkLaunchResult.Launched
            },
        )

        controller.requestInstall(apk)
        advanceUntilIdle()
        controller.openPermissionSettings()

        // Cache evicted while user was in Android Settings.
        assertTrue(apk.delete())
        hasPermission.set(true)
        controller.onActivityResumed()
        advanceUntilIdle()

        val failed = assertInstanceOf(ApkInstallState.Failed::class.java, controller.state.value)
        assertEquals(ApkInstallFailureReason.FILE_MISSING, failed.reason)
        assertNull(failed.apkFile)
        assertEquals(0, launchCount.get())
        assertNull(store.read())
    }

    @Test
    fun `installer unavailable offers share fallback while unsafe path blocks both install and share`(@TempDir tempDir: Path) = runTest {
        val cacheDir = tempDir.resolve("cache").toFile().apply { mkdirs() }
        val outsideDir = tempDir.resolve("outside").toFile().apply { mkdirs() }
        val validApk = createValidApk(File(cacheDir, "app-debug.apk"))
        val outsideApk = createValidApk(File(outsideDir, "outside.apk"))
        val sharedFiles = mutableListOf<File>()
        val launchCalls = AtomicInteger(0)

        val controller = createController(
            scope = this,
            cacheDir = cacheDir,
            canInstall = { true },
            onLaunch = { _, _, _ ->
                launchCalls.incrementAndGet()
                ApkLaunchResult.Failure(
                    reason = ApkInstallFailureReason.INSTALLER_UNAVAILABLE,
                    message = "No package installer is available on this device.",
                )
            },
            onShare = { file, _ ->
                sharedFiles.add(file)
                Result.success(Unit)
            },
        )

        // Installer unavailable on a valid APK -> Failed state still offers Share fallback.
        controller.requestInstall(validApk)
        advanceUntilIdle()
        val unavailable = assertInstanceOf(ApkInstallState.Failed::class.java, controller.state.value)
        assertEquals(ApkInstallFailureReason.INSTALLER_UNAVAILABLE, unavailable.reason)
        assertEquals(validApk.canonicalFile, unavailable.apkFile)
        controller.shareCurrent()
        assertEquals(listOf(validApk.canonicalFile), sharedFiles)

        // Unsafe path outside cacheDir -> never launches installer and never exposes apkFile for Share.
        launchCalls.set(0)
        sharedFiles.clear()
        controller.requestInstall(outsideApk)
        advanceUntilIdle()
        val unsafe = assertInstanceOf(ApkInstallState.Failed::class.java, controller.state.value)
        assertEquals(ApkInstallFailureReason.UNSAFE_PATH, unsafe.reason)
        assertNull(unsafe.apkFile)
        assertEquals(0, launchCalls.get())
        controller.shareCurrent()
        assertTrue(sharedFiles.isEmpty())
    }

    @Test
    fun `settings launch failure surfaces inline error and dismiss clears persisted state`(@TempDir tempDir: Path) = runTest {
        val cacheDir = tempDir.resolve("cache").toFile().apply { mkdirs() }
        val apk = createValidApk(File(cacheDir, "app-debug.apk"))
        val store = InMemoryPendingApkInstallStore()
        val hasPermission = AtomicBoolean(false)
        val launchCount = AtomicInteger(0)

        val controller = createController(
            scope = this,
            cacheDir = cacheDir,
            store = store,
            canInstall = { hasPermission.get() },
            onOpenSettings = { Result.failure(IllegalStateException("Settings screen unavailable")) },
            onLaunch = { _, _, _ ->
                launchCount.incrementAndGet()
                ApkLaunchResult.Launched
            },
        )

        controller.requestInstall(apk)
        advanceUntilIdle()
        controller.openPermissionSettings()

        val needsPerm = assertInstanceOf(ApkInstallState.NeedsInstallPermission::class.java, controller.state.value)
        assertEquals("Settings screen unavailable", needsPerm.settingsLaunchError)
        assertNull(store.read())

        // Dismiss cancels pending state completely.
        controller.dismiss()
        assertEquals(ApkInstallState.Idle, controller.state.value)
        hasPermission.set(true)
        controller.onActivityResumed()
        advanceUntilIdle()
        assertEquals(0, launchCount.get())
    }

    @Test
    fun `persisted pending apk codec round-trips and ignores malformed payloads`() {
        val record = PersistedPendingApkInstall(
            filePath = "/data/user/0/cn.sparkon.tutti/cache/kettu-dl-cache/entries/abc/app-debug.apk",
            displayName = "app-debug.apk",
            mimeType = ApkInstaller.APK_MIME_TYPE,
            createdAtMs = 1_760_000_000_000L,
        )
        val encoded = PersistedPendingApkInstallCodec.encode(record)
        assertEquals(record, PersistedPendingApkInstallCodec.decode(encoded))
        assertNull(PersistedPendingApkInstallCodec.decode(null))
        assertNull(PersistedPendingApkInstallCodec.decode(""))
        assertNull(PersistedPendingApkInstallCodec.decode("{not-valid-json"))
    }

    // --- Test fixtures ---

    private fun createController(
        scope: TestScope,
        cacheDir: File,
        store: PendingApkInstallStore = InMemoryPendingApkInstallStore(),
        canInstall: () -> Boolean = { true },
        onOpenSettings: () -> Result<Unit> = { Result.success(Unit) },
        onLaunch: (File, String, String) -> ApkLaunchResult = { _, _, _ -> ApkLaunchResult.Launched },
        onShare: (File, String) -> Result<Unit> = { _, _ -> Result.success(Unit) },
        clockMs: () -> Long = { 1_000_000L },
    ): ApkInstallController = ApkInstallController(
        scope = scope,
        allowedRootsProvider = { listOf(cacheDir) },
        store = store,
        canInstallPackages = canInstall,
        openPermissionSettingsAction = onOpenSettings,
        launchInstallerAction = onLaunch,
        shareFileAction = onShare,
        ioDispatcher = UnconfinedTestDispatcher(scope.testScheduler),
        clockMs = clockMs,
    )

    private class InMemoryPendingApkInstallStore : PendingApkInstallStore {
        private var current: PersistedPendingApkInstall? = null
        override fun read(): PersistedPendingApkInstall? = current
        override fun write(record: PersistedPendingApkInstall) {
            current = record
        }

        override fun clear() {
            current = null
        }
    }

    private fun createValidApk(file: File): File =
        createZip(
            file = file,
            entries = mapOf(
                "AndroidManifest.xml" to byteArrayOf(0x03, 0x00, 0x08, 0x00),
                "classes.dex" to byteArrayOf(0x64, 0x65, 0x78, 0x0A),
            ),
        )

    private fun createZip(file: File, entries: Map<String, ByteArray>): File {
        file.parentFile?.mkdirs()
        ZipOutputStream(FileOutputStream(file)).use { zip ->
            for ((name, bytes) in entries) {
                zip.putNextEntry(ZipEntry(name))
                zip.write(bytes)
                zip.closeEntry()
            }
        }
        return file
    }

    private fun createZipWithDirEntry(file: File, dirName: String): File {
        file.parentFile?.mkdirs()
        ZipOutputStream(FileOutputStream(file)).use { zip ->
            zip.putNextEntry(ZipEntry(dirName))
            zip.closeEntry()
        }
        return file
    }
}
