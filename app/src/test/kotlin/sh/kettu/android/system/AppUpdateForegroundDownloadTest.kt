package cn.sparkon.tutti.system

import kotlinx.coroutines.CoroutineDispatcher
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.ExperimentalCoroutinesApi
import kotlinx.coroutines.test.StandardTestDispatcher
import kotlinx.coroutines.test.UnconfinedTestDispatcher
import okhttp3.Call
import okhttp3.Callback
import okhttp3.MediaType.Companion.toMediaType
import okhttp3.Protocol
import okhttp3.Request
import okhttp3.Response
import okhttp3.ResponseBody
import okhttp3.ResponseBody.Companion.toResponseBody
import okio.BufferedSource
import okio.Timeout
import okio.buffer
import okio.source
import org.junit.jupiter.api.Assertions.assertEquals
import org.junit.jupiter.api.Assertions.assertFalse
import org.junit.jupiter.api.Assertions.assertInstanceOf
import org.junit.jupiter.api.Assertions.assertNull
import org.junit.jupiter.api.Assertions.assertTrue
import org.junit.jupiter.api.Test
import org.junit.jupiter.api.io.TempDir
import cn.sparkon.tutti.app.AppForegroundState
import sh.kettu.kit.update.AndroidReleaseInfo
import sh.kettu.kit.update.AppUpdateHelper
import java.io.File
import java.io.IOException
import java.io.InputStream
import java.util.concurrent.CopyOnWriteArrayList
import java.util.concurrent.CountDownLatch
import java.util.concurrent.Executors
import java.util.concurrent.TimeUnit
import java.util.concurrent.atomic.AtomicBoolean
import java.util.concurrent.atomic.AtomicInteger
import java.util.concurrent.atomic.AtomicLong

@OptIn(ExperimentalCoroutinesApi::class)
class AppUpdateForegroundDownloadTest {

    // --- 1. Foreground service state machine ---

    @Test
    fun `state machine runs normal start, progress update, and stop lifecycle`() {
        val sm = UpdateDownloadServiceStateMachine()
        val snap0 = UpdateDownloadNotificationSnapshot(version = "0.0.36", downloadedBytes = 0L, totalBytes = 1000L)

        val startAction = sm.start(generation = 1L, snapshot = snap0)
        assertEquals(UpdateServiceDispatchAction.StartForegroundService(1L, snap0), startAction)
        assertInstanceOf(UpdateDownloadServiceState.Starting::class.java, sm.state)

        // Progress updates while still Starting are buffered into Starting without firing duplicate starts.
        val snap25 = snap0.copy(downloadedBytes = 250L)
        assertEquals(UpdateServiceDispatchAction.NoOp, sm.update(generation = 1L, snapshot = snap25))

        val cmd = sm.onServiceStartCommand(startedAsForeground = true, fallbackSnapshot = snap0)
        assertEquals(UpdateServiceCommandAction.PromoteAndRun(1L, snap25), cmd)

        // Another update arrives mid-promotion; onPromoteResult instructs a refresh.
        val snap50 = snap0.copy(downloadedBytes = 500L)
        assertEquals(UpdateServiceDispatchAction.NoOp, sm.update(generation = 1L, snapshot = snap50))

        val promoteAction = sm.onPromoteResult(
            succeeded = true,
            promotedGeneration = 1L,
            promotedSnapshot = snap25,
        )
        assertEquals(UpdateServicePromoteAction.KeepRunning(refreshSnapshot = snap50), promoteAction)
        assertEquals(UpdateDownloadServiceState.Running(1L, snap50), sm.state)

        // While Running, progress updates dispatch in-place notification updates.
        val snap75 = snap0.copy(downloadedBytes = 750L)
        assertEquals(UpdateServiceDispatchAction.UpdateNotification(snap75), sm.update(generation = 1L, snapshot = snap75))

        // Stopping matching generation transitions cleanly to Idle.
        assertEquals(UpdateServiceDispatchAction.StopService, sm.stop(generation = 1L))
        assertEquals(UpdateDownloadServiceState.Idle, sm.state)
    }

    @Test
    fun `state machine promotes before stopping when cancelled during Starting after startForegroundService`() {
        val sm = UpdateDownloadServiceStateMachine()
        val snap = UpdateDownloadNotificationSnapshot(version = "0.0.36", downloadedBytes = 0L, totalBytes = 1000L)

        assertInstanceOf(UpdateServiceDispatchAction.StartForegroundService::class.java, sm.start(1L, snap))
        // Cancelled before onStartCommand runs.
        assertEquals(UpdateServiceDispatchAction.NoOp, sm.stop(1L))
        assertEquals(UpdateDownloadServiceState.Starting(1L, snap, stopPending = true), sm.state)

        // Must promote first before stopping to satisfy Android 12+ startForegroundService() contract.
        val cmd = sm.onServiceStartCommand(startedAsForeground = true, fallbackSnapshot = snap)
        assertEquals(UpdateServiceCommandAction.PromoteThenStop(snap), cmd)
        assertEquals(UpdateDownloadServiceState.Idle, sm.state)
    }

    @Test
    fun `state machine stops immediately if not started as foreground and ignores stale generations`() {
        val sm = UpdateDownloadServiceStateMachine()
        val snap1 = UpdateDownloadNotificationSnapshot(version = "0.0.36", downloadedBytes = 0L, totalBytes = 1000L)
        val snap2 = UpdateDownloadNotificationSnapshot(version = "0.0.37", downloadedBytes = 0L, totalBytes = 2000L)

        // Cold idle onStartCommand without startForegroundService stops immediately.
        assertEquals(
            UpdateServiceCommandAction.StopImmediately(wasForeground = false),
            sm.onServiceStartCommand(startedAsForeground = false, fallbackSnapshot = snap1),
        )

        // Start gen 1 -> stop gen 1 -> supersede with gen 2 before onStartCommand arrives.
        sm.start(1L, snap1)
        sm.stop(1L)
        assertEquals(UpdateServiceDispatchAction.NoOp, sm.start(2L, snap2))

        val cmd = sm.onServiceStartCommand(startedAsForeground = true, fallbackSnapshot = snap1)
        assertEquals(UpdateServiceCommandAction.PromoteAndRun(2L, snap2), cmd)
        assertEquals(
            UpdateServicePromoteAction.KeepRunning(refreshSnapshot = null),
            sm.onPromoteResult(succeeded = true, promotedGeneration = 2L, promotedSnapshot = snap2),
        )

        // Stale gen 1 updates and stops are ignored while gen 2 is active.
        assertEquals(UpdateServiceDispatchAction.NoOp, sm.update(1L, snap1.copy(downloadedBytes = 500L)))
        assertEquals(UpdateServiceDispatchAction.NoOp, sm.stop(1L))
        assertEquals(UpdateDownloadServiceState.Running(2L, snap2), sm.state)
    }

    @Test
    fun `state machine handles dispatch failure, promote failure, API 35 timeout, and unexpected destroy`() {
        val sm = UpdateDownloadServiceStateMachine()
        val snap = UpdateDownloadNotificationSnapshot(version = "0.0.36", downloadedBytes = 0L, totalBytes = 1000L)

        // Dispatch failure resets Starting back to Idle.
        sm.start(1L, snap)
        sm.onStartDispatchFailed(1L)
        assertEquals(UpdateDownloadServiceState.Idle, sm.state)

        // Promote failure resets to Idle and requests stopSelf(wasForeground = false).
        sm.start(2L, snap)
        sm.onServiceStartCommand(startedAsForeground = true, fallbackSnapshot = snap)
        assertEquals(
            UpdateServicePromoteAction.StopSelf(wasForeground = false),
            sm.onPromoteResult(succeeded = false, promotedGeneration = 2L, promotedSnapshot = snap),
        )
        assertEquals(UpdateDownloadServiceState.Idle, sm.state)

        // Android 15+ onTimeout reports active generation and resets to Idle.
        sm.start(3L, snap)
        sm.onServiceStartCommand(startedAsForeground = true, fallbackSnapshot = snap)
        sm.onPromoteResult(succeeded = true, promotedGeneration = 3L, promotedSnapshot = snap)
        assertEquals(3L, sm.onServiceTimeout())
        assertEquals(UpdateDownloadServiceState.Idle, sm.state)

        // Unexpected destroy resets Running to Idle.
        sm.start(4L, snap)
        sm.onServiceStartCommand(startedAsForeground = true, fallbackSnapshot = snap)
        sm.onPromoteResult(succeeded = true, promotedGeneration = 4L, promotedSnapshot = snap)
        assertEquals(4L, sm.onServiceDestroyed())
        assertEquals(UpdateDownloadServiceState.Idle, sm.state)
    }

    // --- 2. Notification progress throttling ---

    @Test
    fun `progress throttle emits initial, rate-limits bursts, forces 100 percent and verifying transition`() {
        val throttle = UpdateNotificationProgressThrottle(minIntervalMs = 500L)
        val base = UpdateDownloadNotificationSnapshot(version = "0.0.36", downloadedBytes = 0L, totalBytes = 1000L)

        assertTrue(throttle.shouldEmit(base, nowMs = 1000L))
        // Burst within 500ms is dropped.
        assertFalse(throttle.shouldEmit(base.copy(downloadedBytes = 100L), nowMs = 1200L))
        // After 500ms with percent change is emitted.
        assertTrue(throttle.shouldEmit(base.copy(downloadedBytes = 250L), nowMs = 1500L))
        // After 500ms with identical percent (25%) is skipped.
        assertFalse(throttle.shouldEmit(base.copy(downloadedBytes = 254L), nowMs = 2100L))
        // Completion (100%) emits immediately even inside minIntervalMs.
        assertTrue(throttle.shouldEmit(base.copy(downloadedBytes = 1000L), nowMs = 2200L))
        // Duplicate 100% is skipped.
        assertFalse(throttle.shouldEmit(base.copy(downloadedBytes = 1000L), nowMs = 2800L))
        // Phase transition to VERIFYING emits immediately once, then deduplicates.
        val verifying = base.copy(downloadedBytes = 1000L, phase = UpdateDownloadNotificationPhase.VERIFYING)
        assertTrue(throttle.shouldEmit(verifying, nowMs = 2210L))
        assertFalse(throttle.shouldEmit(verifying, nowMs = 3000L))
    }

    // --- 3. Persistence codec security & validation ---

    @Test
    fun `persisted update record codec round-trips valid record and rejects untrusted or malformed payloads`() {
        val payload = "kettu-apk-bytes".toByteArray()
        val release = sampleRelease(version = "0.0.36", bytes = payload)
        val record = PersistedUpdateRecord(
            release = release,
            phase = PersistedUpdatePhase.READY_TO_INSTALL,
            errorMessage = null,
        )

        val encoded = PersistedUpdateRecordCodec.encode(record)
        assertEquals(record, PersistedUpdateRecordCodec.decode(encoded))

        // Untrusted URL rejected.
        val untrusted = PersistedUpdateRecordCodec.encode(
            record.copy(release = release.copy(url = "https://evil.example.com/Kettu.apk")),
        )
        assertNull(PersistedUpdateRecordCodec.decode(untrusted))

        // Invalid SHA-256 rejected.
        val badSha = PersistedUpdateRecordCodec.encode(
            record.copy(release = release.copy(sha256 = "not-a-hash")),
        )
        assertNull(PersistedUpdateRecordCodec.decode(badSha))

        // Corrupt JSON / unknown phase rejected.
        assertNull(PersistedUpdateRecordCodec.decode("{invalid"))
        assertNull(PersistedUpdateRecordCodec.decode("""{"phase":"UNKNOWN","version":"0.0.36"}"""))
    }

    // --- 4. Controller foreground download, background completion, cancel, error, timeout, & recovery ---

    @Test
    fun `foreground download starts foreground service, updates progress and verifying, stops service, and launches installer`(@TempDir tempDir: File) {
        val apkBytes = ByteArray(48 * 1024) { (it % 251).toByte() }
        val release = sampleRelease(version = "0.0.36", bytes = apkBytes)
        val prefs = InMemoryUpdatePrefs()
        val host = FakeUpdateForegroundHost()
        val clock = AtomicLong(10_000L)
        val launchedFiles = CopyOnWriteArrayList<File>()

        val callFactory = FakeCallFactory { req ->
            // Advance synthetic clock per chunk so UI and notification throttle emit deterministically.
            val chunkStream = ChunkedInputStream(
                data = apkBytes,
                chunkSize = 16 * 1024,
                onChunk = { clock.addAndGet(600L) },
            )
            streamingResponse(req, chunkStream, apkBytes.size.toLong())
        }

        val controller = buildController(
            updatesDir = tempDir,
            callFactory = callFactory,
            prefs = prefs,
            foregroundHost = host,
            isAppInForeground = { true },
            canInstallPackages = { true },
            launchInstaller = { _, file ->
                launchedFiles.add(file)
                Result.success(Unit)
            },
            clockMs = { clock.get() },
        )

        controller.downloadAndInstall(release)
        awaitCondition { controller.state.value is AppUpdateState.ReadyToInstall }

        assertEquals(1, host.starts.size)
        assertEquals("0.0.36", host.starts.first().second.version)
        assertTrue(host.updates.any { it.second.phase == UpdateDownloadNotificationPhase.DOWNLOADING && it.second.downloadedBytes > 0L })
        assertTrue(host.updates.any { it.second.phase == UpdateDownloadNotificationPhase.VERIFYING })
        assertTrue(host.stopCount.get() >= 1)
        assertTrue(host.resultNotifications.isEmpty(), "Foreground install should not post redundant background result notification")
        assertEquals(1, launchedFiles.size)
        assertTrue(launchedFiles.first().isFile)
        assertEquals(
            PersistedUpdatePhase.READY_TO_INSTALL,
            PersistedUpdateRecordCodec.decode(prefs.getString(AppUpdateController.KEY_PERSISTED_RECORD, null))?.phase,
        )
    }

    @Test
    fun `background download completes cleanly, defers BAL installer launch, posts Ready notification, and installs once on resume`(@TempDir tempDir: File) {
        val apkBytes = ByteArray(32 * 1024) { (it % 199).toByte() }
        val release = sampleRelease(version = "0.0.36", bytes = apkBytes)
        val prefs = InMemoryUpdatePrefs()
        val host = FakeUpdateForegroundHost()
        val inForeground = AtomicBoolean(true)
        val firstChunkStarted = CountDownLatch(1)
        val allowFinish = CountDownLatch(1)
        val launchedCount = AtomicInteger(0)

        val callFactory = FakeCallFactory { req ->
            val stream = GatedInputStream(
                data = apkBytes,
                splitAt = 16 * 1024,
                onFirstPartRead = { firstChunkStarted.countDown() },
                releaseGate = allowFinish,
            )
            streamingResponse(req, stream, apkBytes.size.toLong())
        }

        val controller = buildController(
            updatesDir = tempDir,
            callFactory = callFactory,
            prefs = prefs,
            foregroundHost = host,
            isAppInForeground = { inForeground.get() },
            canInstallPackages = { true },
            launchInstaller = { _, _ ->
                launchedCount.incrementAndGet()
                Result.success(Unit)
            },
        )

        controller.downloadAndInstall(release)
        assertTrue(firstChunkStarted.await(5, TimeUnit.SECONDS))

        // App moves to background mid-download.
        inForeground.set(false)
        allowFinish.countDown()

        awaitCondition { controller.state.value is AppUpdateState.ReadyToInstall }

        // Must NOT launch Activity from background (Android 10+ BAL); must post ReadyToInstall notification.
        assertEquals(0, launchedCount.get())
        assertTrue(host.stopCount.get() >= 1)
        assertEquals(
            listOf<UpdateResultNotification>(UpdateResultNotification.ReadyToInstall("0.0.36")),
            host.resultNotifications,
        )

        // Returning to foreground launches the installer once and cancels the completion notification.
        inForeground.set(true)
        val cancelsBefore = host.resultCancelCount.get()
        controller.onActivityResumed()
        assertEquals(1, launchedCount.get())
        assertTrue(host.resultCancelCount.get() > cancelsBefore)

        // Subsequent onActivityResumed (e.g. user cancels system installer) does not re-launch in a loop.
        controller.onActivityResumed()
        assertEquals(1, launchedCount.get())
    }

    @Test
    fun `background download without install permission posts NeedsInstallPermission notification and resumes after grant`(@TempDir tempDir: File) {
        val apkBytes = ByteArray(16 * 1024) { 0x42 }
        val release = sampleRelease(version = "0.0.36", bytes = apkBytes)
        val host = FakeUpdateForegroundHost()
        val canInstall = AtomicBoolean(false)
        val launchedCount = AtomicInteger(0)

        val controller = buildController(
            updatesDir = tempDir,
            callFactory = FakeCallFactory { req ->
                streamingResponse(req, apkBytes.inputStream(), apkBytes.size.toLong())
            },
            prefs = InMemoryUpdatePrefs(),
            foregroundHost = host,
            isAppInForeground = { false },
            canInstallPackages = { canInstall.get() },
            launchInstaller = { _, _ ->
                launchedCount.incrementAndGet()
                Result.success(Unit)
            },
        )

        controller.downloadAndInstall(release)
        awaitCondition { controller.state.value is AppUpdateState.NeedsInstallPermission }

        assertEquals(0, launchedCount.get())
        assertEquals(
            listOf<UpdateResultNotification>(UpdateResultNotification.NeedsInstallPermission("0.0.36")),
            host.resultNotifications,
        )

        // User enables install permission and returns to Kettu.
        canInstall.set(true)
        controller.onActivityResumed()
        assertEquals(1, launchedCount.get())
        assertInstanceOf(AppUpdateState.ReadyToInstall::class.java, controller.state.value)
    }

    @Test
    fun `cancelDownload aborts active OkHttp call, removes part file, stops foreground service, and restores Available`(@TempDir tempDir: File) {
        val apkBytes = ByteArray(32 * 1024) { 0x11 }
        val release = sampleRelease(version = "0.0.36", bytes = apkBytes)
        val prefs = InMemoryUpdatePrefs()
        val host = FakeUpdateForegroundHost()
        val firstChunkStarted = CountDownLatch(1)
        val releaseGate = CountDownLatch(1)
        lateinit var activeCall: FakeCall

        val callFactory = FakeCallFactory { req ->
            val stream = GatedInputStream(
                data = apkBytes,
                splitAt = 8 * 1024,
                onFirstPartRead = { firstChunkStarted.countDown() },
                releaseGate = releaseGate,
            )
            streamingResponse(req, stream, apkBytes.size.toLong())
        }.also { factory ->
            factory.onCallCreated = { activeCall = it }
        }

        val controller = buildController(
            updatesDir = tempDir,
            callFactory = callFactory,
            prefs = prefs,
            foregroundHost = host,
            isAppInForeground = { false },
        )

        controller.downloadAndInstall(release)
        assertTrue(firstChunkStarted.await(5, TimeUnit.SECONDS))

        controller.cancelDownload()
        releaseGate.countDown()

        assertEquals(AppUpdateState.Available(release), controller.state.value)
        assertTrue(activeCall.isCanceled())
        assertTrue(host.stopCount.get() >= 1)
        assertNull(prefs.getString(AppUpdateController.KEY_PERSISTED_RECORD, null))
        awaitCondition { tempDir.listFiles().orEmpty().none { it.name.endsWith(".part") } }
    }

    @Test
    fun `background download failure posts Failed notification and retryDownloadFromNotification recovers cleanly`(@TempDir tempDir: File) {
        val apkBytes = ByteArray(16 * 1024) { 0x5A }
        val release = sampleRelease(version = "0.0.36", bytes = apkBytes)
        val prefs = InMemoryUpdatePrefs()
        val host = FakeUpdateForegroundHost()
        val attempt = AtomicInteger(0)

        val callFactory = FakeCallFactory { req ->
            if (attempt.incrementAndGet() == 1) {
                throw IOException("Network dropped")
            }
            streamingResponse(req, apkBytes.inputStream(), apkBytes.size.toLong())
        }

        val controller = buildController(
            updatesDir = tempDir,
            callFactory = callFactory,
            prefs = prefs,
            foregroundHost = host,
            isAppInForeground = { false },
            canInstallPackages = { true },
        )

        controller.downloadAndInstall(release)
        awaitCondition { controller.state.value is AppUpdateState.Failed }

        val failed = controller.state.value as AppUpdateState.Failed
        assertEquals("Network dropped", failed.message)
        assertEquals(
            listOf<UpdateResultNotification>(UpdateResultNotification.Failed("0.0.36", "Network dropped")),
            host.resultNotifications,
        )
        assertTrue(host.stopCount.get() >= 1)

        // Tapping Retry on the failure notification clears the failure notice and restarts via FGS.
        host.resultNotifications.clear()
        controller.retryDownloadFromNotification()
        awaitCondition { controller.state.value is AppUpdateState.ReadyToInstall }

        assertEquals(2, host.starts.size)
        assertEquals(
            listOf<UpdateResultNotification>(UpdateResultNotification.ReadyToInstall("0.0.36")),
            host.resultNotifications,
        )
    }

    @Test
    fun `Android 15 foreground service timeout aborts active download cleanly and posts failure notification`(@TempDir tempDir: File) {
        val apkBytes = ByteArray(32 * 1024) { 0x22 }
        val release = sampleRelease(version = "0.0.36", bytes = apkBytes)
        val prefs = InMemoryUpdatePrefs()
        val host = FakeUpdateForegroundHost()
        val firstChunkStarted = CountDownLatch(1)
        val releaseGate = CountDownLatch(1)
        lateinit var activeCall: FakeCall

        val callFactory = FakeCallFactory { req ->
            val stream = GatedInputStream(
                data = apkBytes,
                splitAt = 8 * 1024,
                onFirstPartRead = { firstChunkStarted.countDown() },
                releaseGate = releaseGate,
            )
            streamingResponse(req, stream, apkBytes.size.toLong())
        }.also { it.onCallCreated = { call -> activeCall = call } }

        val controller = buildController(
            updatesDir = tempDir,
            callFactory = callFactory,
            prefs = prefs,
            foregroundHost = host,
            isAppInForeground = { false },
        )

        controller.downloadAndInstall(release)
        assertTrue(firstChunkStarted.await(5, TimeUnit.SECONDS))

        val activeGen = host.starts.last().first
        // Stale generation timeout must be ignored.
        host.triggerTimeout(activeGen + 99L)
        assertInstanceOf(AppUpdateState.Downloading::class.java, controller.state.value)

        // Matching generation timeout aborts download to Failed and posts failure notification.
        host.triggerTimeout(activeGen)
        releaseGate.countDown()

        val failed = assertInstanceOf(AppUpdateState.Failed::class.java, controller.state.value)
        assertEquals(release, failed.release)
        assertTrue(activeCall.isCanceled())
        assertEquals(1, host.resultNotifications.size)
        assertInstanceOf(UpdateResultNotification.Failed::class.java, host.resultNotifications.single())
        awaitCondition { tempDir.listFiles().orEmpty().none { it.name.endsWith(".part") } }
    }

    @Test
    fun `process restart recovers verified ReadyToInstall APK and notification tap launches installer`(@TempDir tempDir: File) {
        val apkBytes = ByteArray(16 * 1024) { 0x33 }
        val release = sampleRelease(version = "0.0.36", bytes = apkBytes)
        val apkFile = File(tempDir, "Tutti-0.0.36.apk").apply { writeBytes(apkBytes) }
        val prefs = InMemoryUpdatePrefs().apply {
            putString(
                AppUpdateController.KEY_PERSISTED_RECORD,
                PersistedUpdateRecordCodec.encode(
                    PersistedUpdateRecord(release = release, phase = PersistedUpdatePhase.READY_TO_INSTALL),
                ),
            )
        }
        val launched = CopyOnWriteArrayList<File>()
        val host = FakeUpdateForegroundHost()

        val controller = buildController(
            updatesDir = tempDir,
            callFactory = FakeCallFactory { error("Network must not be called during verified recovery") },
            prefs = prefs,
            foregroundHost = host,
            isAppInForeground = { true },
            canInstallPackages = { true },
            launchInstaller = { _, file ->
                launched.add(file)
                Result.success(Unit)
            },
        )

        awaitCondition { controller.state.value is AppUpdateState.ReadyToInstall }
        assertEquals(release, controller.availableRelease.value)
        assertEquals(0, launched.size, "Normal launch should not ambush user with installer popup")

        // Tapping the completion notification opens the dialog and launches the system installer.
        controller.onNotificationOpened(autoLaunchInstaller = true)
        assertTrue(controller.dialogVisible.value)
        assertEquals(listOf(apkFile), launched)
    }

    @Test
    fun `process restart after unknown-source permission grant auto-resumes installer`(@TempDir tempDir: File) {
        val apkBytes = ByteArray(16 * 1024) { 0x44 }
        val release = sampleRelease(version = "0.0.36", bytes = apkBytes)
        File(tempDir, "Tutti-0.0.36.apk").writeBytes(apkBytes)
        val prefs = InMemoryUpdatePrefs().apply {
            putString(
                AppUpdateController.KEY_PERSISTED_RECORD,
                PersistedUpdateRecordCodec.encode(
                    PersistedUpdateRecord(release = release, phase = PersistedUpdatePhase.NEEDS_INSTALL_PERMISSION),
                ),
            )
        }
        val launchedCount = AtomicInteger(0)

        val controller = buildController(
            updatesDir = tempDir,
            callFactory = FakeCallFactory { error("Network must not be called") },
            prefs = prefs,
            foregroundHost = FakeUpdateForegroundHost(),
            isAppInForeground = { true },
            canInstallPackages = { true },
            launchInstaller = { _, _ ->
                launchedCount.incrementAndGet()
                Result.success(Unit)
            },
        )

        awaitCondition { launchedCount.get() == 1 }
        assertTrue(controller.dialogVisible.value)
        assertInstanceOf(AppUpdateState.ReadyToInstall::class.java, controller.state.value)
        assertEquals(
            PersistedUpdatePhase.READY_TO_INSTALL,
            PersistedUpdateRecordCodec.decode(prefs.getString(AppUpdateController.KEY_PERSISTED_RECORD, null))?.phase,
        )
    }

    @Test
    fun `process restart cleans interrupted DOWNLOADING state and removes stale records after upgrade`(@TempDir tempDir: File) {
        val apkBytes = ByteArray(8 * 1024) { 0x55 }
        val release = sampleRelease(version = "0.0.36", bytes = apkBytes)
        val partFile = File(tempDir, "Tutti-0.0.36-1.apk.part").apply { writeBytes(byteArrayOf(1, 2, 3)) }
        val prefs = InMemoryUpdatePrefs().apply {
            putString(
                AppUpdateController.KEY_PERSISTED_RECORD,
                PersistedUpdateRecordCodec.encode(
                    PersistedUpdateRecord(release = release, phase = PersistedUpdatePhase.DOWNLOADING),
                ),
            )
        }

        val recovered = buildController(
            updatesDir = tempDir,
            callFactory = FakeCallFactory { error("No network") },
            prefs = prefs,
            foregroundHost = FakeUpdateForegroundHost(),
            currentVersion = "0.0.35",
            autoCleanupOnInit = true,
        )

        assertEquals(release, recovered.availableRelease.value)
        assertEquals(AppUpdateState.Available(release), recovered.state.value)
        assertNull(prefs.getString(AppUpdateController.KEY_PERSISTED_RECORD, null))
        awaitCondition { !partFile.exists() }

        // When current version is already >= persisted version, persisted record and old APK are cleaned up.
        val oldApk = File(tempDir, "Tutti-0.0.36.apk").apply { writeBytes(apkBytes) }
        prefs.putString(
            AppUpdateController.KEY_PERSISTED_RECORD,
            PersistedUpdateRecordCodec.encode(
                PersistedUpdateRecord(release = release, phase = PersistedUpdatePhase.READY_TO_INSTALL),
            ),
        )
        val upgraded = buildController(
            updatesDir = tempDir,
            callFactory = FakeCallFactory { error("No network") },
            prefs = prefs,
            foregroundHost = FakeUpdateForegroundHost(),
            currentVersion = "0.0.36",
            autoCleanupOnInit = true,
        )
        assertNull(upgraded.availableRelease.value)
        assertEquals(AppUpdateState.Idle, upgraded.state.value)
        assertNull(prefs.getString(AppUpdateController.KEY_PERSISTED_RECORD, null))
        awaitCondition { !oldApk.exists() }
    }

    @Test
    fun `process restart recovers persisted Failed release so notification Retry restarts foreground download`(@TempDir tempDir: File) {
        val apkBytes = ByteArray(12 * 1024) { 0x77 }
        val release = sampleRelease(version = "0.0.36", bytes = apkBytes)
        val prefs = InMemoryUpdatePrefs().apply {
            putString(
                AppUpdateController.KEY_PERSISTED_RECORD,
                PersistedUpdateRecordCodec.encode(
                    PersistedUpdateRecord(
                        release = release,
                        phase = PersistedUpdatePhase.FAILED,
                        errorMessage = "Connection reset",
                    ),
                ),
            )
        }
        val host = FakeUpdateForegroundHost()

        val recovered = buildController(
            updatesDir = tempDir,
            callFactory = FakeCallFactory { req ->
                streamingResponse(req, apkBytes.inputStream(), apkBytes.size.toLong())
            },
            prefs = prefs,
            foregroundHost = host,
            isAppInForeground = { false },
            canInstallPackages = { true },
        )

        val initialFailed = assertInstanceOf(AppUpdateState.Failed::class.java, recovered.state.value)
        assertEquals("Connection reset", initialFailed.message)
        assertEquals(release, recovered.availableRelease.value)

        recovered.retryDownloadFromNotification()
        awaitCondition { recovered.state.value is AppUpdateState.ReadyToInstall }

        assertEquals(1, host.starts.size)
        assertEquals(
            listOf<UpdateResultNotification>(UpdateResultNotification.ReadyToInstall("0.0.36")),
            host.resultNotifications,
        )
    }

    @Test
    fun `security guards reject untrusted URL, untrusted redirect, missing SHA-256, and hash mismatch without leaking FGS`(@TempDir tempDir: File) {
        val apkBytes = ByteArray(4 * 1024) { 0x66 }
        val validRelease = sampleRelease(version = "0.0.36", bytes = apkBytes)
        val host = FakeUpdateForegroundHost()
        val launchedCount = AtomicInteger(0)

        // 1. Untrusted URL
        val controller = buildController(
            updatesDir = tempDir,
            callFactory = FakeCallFactory { error("Should not reach network") },
            prefs = InMemoryUpdatePrefs(),
            foregroundHost = host,
            launchInstaller = { _, _ ->
                launchedCount.incrementAndGet()
                Result.success(Unit)
            },
        )
        controller.downloadAndInstall(validRelease.copy(url = "https://untrusted.example.com/Kettu.apk"))
        assertInstanceOf(AppUpdateState.Failed::class.java, controller.state.value)
        assertEquals(0, host.starts.size)

        // 2. Missing SHA-256
        controller.downloadAndInstall(validRelease.copy(sha256 = null))
        assertInstanceOf(AppUpdateState.Failed::class.java, controller.state.value)
        assertEquals(0, host.starts.size)

        // 3. Untrusted redirect
        val redirectHost = FakeUpdateForegroundHost()
        val redirectController = buildController(
            updatesDir = tempDir,
            callFactory = FakeCallFactory {
                val redirectedReq = Request.Builder().url("https://evil.example.com/Kettu.apk").build()
                streamingResponse(redirectedReq, apkBytes.inputStream(), apkBytes.size.toLong())
            },
            prefs = InMemoryUpdatePrefs(),
            foregroundHost = redirectHost,
            launchInstaller = { _, _ ->
                launchedCount.incrementAndGet()
                Result.success(Unit)
            },
        )
        redirectController.downloadAndInstall(validRelease)
        awaitCondition { redirectController.state.value is AppUpdateState.Failed }
        assertTrue(redirectHost.stopCount.get() >= 1)

        // 4. SHA-256 mismatch
        val mismatchHost = FakeUpdateForegroundHost()
        val mismatchController = buildController(
            updatesDir = tempDir,
            callFactory = FakeCallFactory { req ->
                val tampered = apkBytes.copyOf().apply { this[0] = (this[0].toInt() xor 0xFF).toByte() }
                streamingResponse(req, tampered.inputStream(), tampered.size.toLong())
            },
            prefs = InMemoryUpdatePrefs(),
            foregroundHost = mismatchHost,
            launchInstaller = { _, _ ->
                launchedCount.incrementAndGet()
                Result.success(Unit)
            },
        )
        mismatchController.downloadAndInstall(validRelease)
        awaitCondition { mismatchController.state.value is AppUpdateState.Failed }
        assertTrue(mismatchHost.stopCount.get() >= 1)
        assertEquals(0, launchedCount.get())
        assertFalse(File(tempDir, "Tutti-0.0.36.apk").exists())
    }

    // --- 5. Headless cold-start foreground detection & ready-state check guards ---

    @Test
    fun `AppForegroundState defaults to background for headless cold starts and honors notification launch and leave hints`() {
        val processStarted = AtomicBoolean(false)
        val fg = AppForegroundState(processLifecycleInForeground = { processStarted.get() })

        // Headless cold start (e.g. notification Retry broadcast): no Activity has started yet.
        assertFalse(fg.isInForeground())
        assertTrue(fg.isInBackground)

        // Tapping an update notification invokes openAppUpdateFromNotification() during MainActivity.onCreate()
        // before ProcessLifecycleOwner reaches STARTED.
        fg.onOpeningFromNotification()
        assertTrue(fg.isInForeground())
        assertFalse(fg.isInBackground)

        // Activity enters started/resumed and ProcessLifecycleOwner catches up.
        fg.onActivityStarted()
        processStarted.set(true)
        fg.onEnterForeground()
        fg.onActivityResumed()
        assertTrue(fg.isInForeground())

        // Leaving foreground immediately flips to background ahead of ProcessLifecycleOwner.onStop()'s ~700ms delay.
        fg.onActivityLeavingForeground()
        assertFalse(fg.isInForeground())
        assertTrue(fg.isInBackground)

        processStarted.set(false)
        fg.onEnterBackground()
        assertFalse(fg.isInForeground())

        // Returning to foreground via Activity start flips back immediately.
        fg.onActivityStarted()
        assertTrue(fg.isInForeground())
    }

    @Test
    fun `headless cold-start retryDownloadFromNotification stays background, posts completion notification, and defers installer until resume`(@TempDir tempDir: File) {
        val apkBytes = ByteArray(16 * 1024) { 0x6A }
        val release = sampleRelease(version = "0.0.36", bytes = apkBytes)
        val prefs = InMemoryUpdatePrefs().apply {
            putString(
                AppUpdateController.KEY_PERSISTED_RECORD,
                PersistedUpdateRecordCodec.encode(
                    PersistedUpdateRecord(
                        release = release,
                        phase = PersistedUpdatePhase.FAILED,
                        errorMessage = "Network dropped",
                    ),
                ),
            )
        }
        val host = FakeUpdateForegroundHost()
        val processStarted = AtomicBoolean(false)
        val foregroundState = AppForegroundState(processLifecycleInForeground = { processStarted.get() })
        val launchedCount = AtomicInteger(0)

        val controller = buildController(
            updatesDir = tempDir,
            callFactory = FakeCallFactory { req ->
                streamingResponse(req, apkBytes.inputStream(), apkBytes.size.toLong())
            },
            prefs = prefs,
            foregroundHost = host,
            isAppInForeground = { foregroundState.isInForeground() },
            canInstallPackages = { true },
            launchInstaller = { _, _ ->
                launchedCount.incrementAndGet()
                Result.success(Unit)
            },
        )

        // Trigger Retry from notification broadcast with no Activity ever started.
        controller.retryDownloadFromNotification()
        awaitCondition { controller.state.value is AppUpdateState.ReadyToInstall }

        assertFalse(controller.dialogVisible.value, "Headless notification retry must not mark dialog visible")
        assertEquals(0, launchedCount.get(), "Headless retry must not attempt BAL-blocked installer launch")
        assertEquals(
            listOf<UpdateResultNotification>(UpdateResultNotification.ReadyToInstall("0.0.36")),
            host.resultNotifications,
        )

        // Once the user later opens the app, the deferred installer launches once.
        processStarted.set(true)
        foregroundState.onActivityStarted()
        foregroundState.onActivityResumed()
        controller.onActivityResumed()
        assertEquals(1, launchedCount.get())
        assertTrue(controller.dialogVisible.value)
    }

    @Test
    fun `headless cold-start retryDownloadFromNotification posts NeedsInstallPermission and Failed notifications`(@TempDir tempDir: File) {
        val apkBytes = ByteArray(12 * 1024) { 0x5B }
        val release = sampleRelease(version = "0.0.36", bytes = apkBytes)

        // 1. Missing install permission posts NeedsInstallPermission notification without opening dialog.
        val permPrefs = InMemoryUpdatePrefs().apply {
            putString(
                AppUpdateController.KEY_PERSISTED_RECORD,
                PersistedUpdateRecordCodec.encode(
                    PersistedUpdateRecord(
                        release = release,
                        phase = PersistedUpdatePhase.FAILED,
                        errorMessage = "Timeout",
                    ),
                ),
            )
        }
        val permHost = FakeUpdateForegroundHost()
        val permForeground = AppForegroundState(processLifecycleInForeground = { false })
        val permController = buildController(
            updatesDir = File(tempDir, "perm").apply { mkdirs() },
            callFactory = FakeCallFactory { req ->
                streamingResponse(req, apkBytes.inputStream(), apkBytes.size.toLong())
            },
            prefs = permPrefs,
            foregroundHost = permHost,
            isAppInForeground = { permForeground.isInForeground() },
            canInstallPackages = { false },
        )

        permController.retryDownloadFromNotification()
        awaitCondition { permController.state.value is AppUpdateState.NeedsInstallPermission }

        assertFalse(permController.dialogVisible.value)
        assertEquals(
            listOf<UpdateResultNotification>(UpdateResultNotification.NeedsInstallPermission("0.0.36")),
            permHost.resultNotifications,
        )

        // 2. Repeated failure during headless retry posts Failed notification instead of dropping it.
        val failPrefs = InMemoryUpdatePrefs().apply {
            putString(
                AppUpdateController.KEY_PERSISTED_RECORD,
                PersistedUpdateRecordCodec.encode(
                    PersistedUpdateRecord(
                        release = release,
                        phase = PersistedUpdatePhase.FAILED,
                        errorMessage = "First failure",
                    ),
                ),
            )
        }
        val failHost = FakeUpdateForegroundHost()
        val failForeground = AppForegroundState(processLifecycleInForeground = { false })
        val failController = buildController(
            updatesDir = File(tempDir, "fail").apply { mkdirs() },
            callFactory = FakeCallFactory { throw IOException("Still offline") },
            prefs = failPrefs,
            foregroundHost = failHost,
            isAppInForeground = { failForeground.isInForeground() },
            canInstallPackages = { true },
        )

        failController.retryDownloadFromNotification()
        awaitCondition {
            val st = failController.state.value
            st is AppUpdateState.Failed && st.message == "Still offline"
        }

        assertFalse(failController.dialogVisible.value)
        assertEquals(
            listOf<UpdateResultNotification>(UpdateResultNotification.Failed("0.0.36", "Still offline")),
            failHost.resultNotifications,
        )
    }

    @Test
    fun `headless cold-start restorePersistedState defers auto-launch until Activity resumes`(@TempDir tempDir: File) {
        val apkBytes = ByteArray(16 * 1024) { 0x4E }
        val release = sampleRelease(version = "0.0.36", bytes = apkBytes)
        File(tempDir, "Tutti-0.0.36.apk").writeBytes(apkBytes)
        val prefs = InMemoryUpdatePrefs().apply {
            putString(
                AppUpdateController.KEY_PERSISTED_RECORD,
                PersistedUpdateRecordCodec.encode(
                    PersistedUpdateRecord(
                        release = release,
                        phase = PersistedUpdatePhase.NEEDS_INSTALL_PERMISSION,
                    ),
                ),
            )
        }
        val processStarted = AtomicBoolean(false)
        val foregroundState = AppForegroundState(processLifecycleInForeground = { processStarted.get() })
        val launchedCount = AtomicInteger(0)

        val controller = buildController(
            updatesDir = tempDir,
            callFactory = FakeCallFactory { error("Network must not be called") },
            prefs = prefs,
            foregroundHost = FakeUpdateForegroundHost(),
            isAppInForeground = { foregroundState.isInForeground() },
            canInstallPackages = { true },
            launchInstaller = { _, _ ->
                launchedCount.incrementAndGet()
                Result.success(Unit)
            },
        )

        awaitCondition { controller.state.value is AppUpdateState.ReadyToInstall }
        assertEquals(0, launchedCount.get(), "Headless restore must not launch installer in background")
        assertFalse(controller.dialogVisible.value)

        // When the Activity actually resumes, the deferred install launches once.
        processStarted.set(true)
        foregroundState.onActivityStarted()
        foregroundState.onActivityResumed()
        controller.onActivityResumed()
        assertEquals(1, launchedCount.get())
        assertTrue(controller.dialogVisible.value)
    }

    @Test
    fun `silent checkForUpdates preserves ReadyToInstall for same version or error and switches smoothly on newer version`(@TempDir tempDir: File) {
        val apkBytes = ByteArray(16 * 1024) { 0x7C }
        val release36 = sampleRelease(version = "0.0.36", bytes = apkBytes)
        val release37 = sampleRelease(version = "0.0.37", bytes = ByteArray(16 * 1024) { 0x7D })
        val prefs = InMemoryUpdatePrefs()
        val host = FakeUpdateForegroundHost()
        val inForeground = AtomicBoolean(false)
        val clock = AtomicLong(100_000_000L)
        val launchedCount = AtomicInteger(0)
        val latestRequests = AtomicInteger(0)
        val remoteMode = AtomicInteger(0) // 0 = same 0.0.36, 1 = network error, 2 = newer 0.0.37
        val ioDispatcher = StandardTestDispatcher()

        val callFactory = FakeCallFactory { req ->
            if (req.url.toString() == AppUpdateHelper.DEFAULT_LATEST_URL) {
                latestRequests.incrementAndGet()
                when (remoteMode.get()) {
                    0 -> jsonResponse(req, release36)
                    1 -> throw IOException("Feed unavailable")
                    else -> jsonResponse(req, release37)
                }
            } else {
                streamingResponse(req, apkBytes.inputStream(), apkBytes.size.toLong())
            }
        }

        val controller = buildController(
            updatesDir = tempDir,
            callFactory = callFactory,
            prefs = prefs,
            foregroundHost = host,
            isAppInForeground = { inForeground.get() },
            canInstallPackages = { true },
            launchInstaller = { _, _ ->
                launchedCount.incrementAndGet()
                Result.success(Unit)
            },
            clockMs = { clock.get() },
            ioDispatcher = ioDispatcher,
        )

        // Complete a background download (with dialog hidden) so state is ReadyToInstall with pendingInstallerLaunch = true.
        controller.downloadAndInstall(release36)
        controller.dismissDialog()
        ioDispatcher.scheduler.advanceUntilIdle()
        assertInstanceOf(AppUpdateState.ReadyToInstall::class.java, controller.state.value)
        assertEquals(0, launchedCount.get())
        assertFalse(controller.dialogVisible.value)

        // 1. Silent check returning the same version (0.0.36) must never enter Checking and must keep ReadyToInstall intact.
        remoteMode.set(0)
        controller.checkForUpdates(manual = false)
        assertInstanceOf(AppUpdateState.ReadyToInstall::class.java, controller.state.value)
        // Duplicate call while check is in flight must be ignored.
        controller.checkForUpdates(manual = false)
        ioDispatcher.scheduler.advanceUntilIdle()
        assertEquals(1, latestRequests.get())
        assertInstanceOf(AppUpdateState.ReadyToInstall::class.java, controller.state.value)
        assertEquals(release36, (controller.state.value as AppUpdateState.ReadyToInstall).release)
        assertFalse(controller.dialogVisible.value)

        // Returning to foreground still triggers deferred installer launch once.
        inForeground.set(true)
        controller.onActivityResumed()
        assertEquals(1, launchedCount.get())

        // 2. Advance past 6h throttle; network failure during silent check must not clobber ReadyToInstall.
        clock.addAndGet(7L * 60L * 60L * 1000L)
        remoteMode.set(1)
        controller.checkForUpdates(manual = false)
        assertInstanceOf(AppUpdateState.ReadyToInstall::class.java, controller.state.value)
        ioDispatcher.scheduler.advanceUntilIdle()
        assertEquals(2, latestRequests.get())
        assertInstanceOf(AppUpdateState.ReadyToInstall::class.java, controller.state.value)

        // 3. Advance past 6h throttle; remote publishing strictly newer 0.0.37 switches cleanly to Available(0.0.37).
        clock.addAndGet(7L * 60L * 60L * 1000L)
        remoteMode.set(2)
        val cancelsBefore = host.resultCancelCount.get()
        controller.checkForUpdates(manual = false)
        assertInstanceOf(AppUpdateState.ReadyToInstall::class.java, controller.state.value)
        ioDispatcher.scheduler.advanceUntilIdle()
        assertEquals(3, latestRequests.get())
        val switched = assertInstanceOf(AppUpdateState.Available::class.java, controller.state.value)
        assertEquals("0.0.37", switched.release.version)
        assertEquals(release37, controller.availableRelease.value)
        assertTrue(controller.dialogVisible.value)
        assertNull(prefs.getString(AppUpdateController.KEY_PERSISTED_RECORD, null))
        assertTrue(host.resultCancelCount.get() > cancelsBefore)
        // Resuming must NOT launch the superseded 0.0.36 APK.
        controller.onActivityResumed()
        assertEquals(1, launchedCount.get())
    }

    @Test
    fun `silent checkForUpdates preserves NeedsInstallPermission and does not open dialog when headless`(@TempDir tempDir: File) {
        val apkBytes = ByteArray(12 * 1024) { 0x39 }
        val release36 = sampleRelease(version = "0.0.36", bytes = apkBytes)
        val canInstall = AtomicBoolean(false)
        val launchedCount = AtomicInteger(0)
        val latestRequests = AtomicInteger(0)
        val ioDispatcher = StandardTestDispatcher()

        val callFactory = FakeCallFactory { req ->
            if (req.url.toString() == AppUpdateHelper.DEFAULT_LATEST_URL) {
                latestRequests.incrementAndGet()
                jsonResponse(req, release36)
            } else {
                streamingResponse(req, apkBytes.inputStream(), apkBytes.size.toLong())
            }
        }

        val controller = buildController(
            updatesDir = File(tempDir, "needs-perm").apply { mkdirs() },
            callFactory = callFactory,
            prefs = InMemoryUpdatePrefs(),
            foregroundHost = FakeUpdateForegroundHost(),
            isAppInForeground = { false },
            canInstallPackages = { canInstall.get() },
            launchInstaller = { _, _ ->
                launchedCount.incrementAndGet()
                Result.success(Unit)
            },
            clockMs = { 100_000_000L },
            ioDispatcher = ioDispatcher,
        )

        controller.downloadAndInstall(release36)
        controller.dismissDialog()
        ioDispatcher.scheduler.advanceUntilIdle()
        assertInstanceOf(AppUpdateState.NeedsInstallPermission::class.java, controller.state.value)
        assertFalse(controller.dialogVisible.value)

        controller.checkForUpdates(manual = false)
        assertInstanceOf(AppUpdateState.NeedsInstallPermission::class.java, controller.state.value)
        ioDispatcher.scheduler.advanceUntilIdle()
        assertEquals(1, latestRequests.get())
        assertInstanceOf(AppUpdateState.NeedsInstallPermission::class.java, controller.state.value)
        assertFalse(controller.dialogVisible.value)

        // Granting permission and resuming still launches the verified APK.
        canInstall.set(true)
        controller.onActivityResumed()
        assertEquals(1, launchedCount.get())
        assertInstanceOf(AppUpdateState.ReadyToInstall::class.java, controller.state.value)

        // Headless silent check from Idle updates availableRelease/state without opening dialog.
        val headlessIo = StandardTestDispatcher()
        val headlessRequests = AtomicInteger(0)
        val headlessController = buildController(
            updatesDir = File(tempDir, "headless-check").apply { mkdirs() },
            callFactory = FakeCallFactory { req ->
                headlessRequests.incrementAndGet()
                jsonResponse(req, release36)
            },
            prefs = InMemoryUpdatePrefs(),
            foregroundHost = FakeUpdateForegroundHost(),
            isAppInForeground = { false },
            clockMs = { 100_000_000L },
            ioDispatcher = headlessIo,
        )
        headlessController.checkForUpdates(manual = false)
        headlessIo.scheduler.advanceUntilIdle()
        assertInstanceOf(AppUpdateState.Available::class.java, headlessController.state.value)
        assertEquals(1, headlessRequests.get())
        assertEquals(release36, headlessController.availableRelease.value)
        assertFalse(headlessController.dialogVisible.value, "Headless silent check must not set dialogVisible")
    }

    @Test
    fun `checkForUpdates skips while cold-start restoreInFlight is verifying cached APK`(@TempDir tempDir: File) {
        val apkBytes = ByteArray(16 * 1024) { 0x62 }
        val release = sampleRelease(version = "0.0.36", bytes = apkBytes)
        File(tempDir, "Tutti-0.0.36.apk").writeBytes(apkBytes)
        val prefs = InMemoryUpdatePrefs().apply {
            putString(
                AppUpdateController.KEY_PERSISTED_RECORD,
                PersistedUpdateRecordCodec.encode(
                    PersistedUpdateRecord(
                        release = release,
                        phase = PersistedUpdatePhase.READY_TO_INSTALL,
                    ),
                ),
            )
        }
        val ioDispatcher = StandardTestDispatcher()
        val networkCalls = AtomicInteger(0)

        val controller = buildController(
            updatesDir = tempDir,
            callFactory = FakeCallFactory { req ->
                networkCalls.incrementAndGet()
                jsonResponse(req, release)
            },
            prefs = prefs,
            foregroundHost = FakeUpdateForegroundHost(),
            isAppInForeground = { true },
            canInstallPackages = { true },
            clockMs = { 100_000_000L },
            ioDispatcher = ioDispatcher,
        )

        // Restore SHA-256 verification is queued on ioDispatcher (restoreInFlight == true).
        assertInstanceOf(AppUpdateState.Available::class.java, controller.state.value)

        // Silent check while restore is in flight must not overwrite state with Checking or hit network.
        controller.checkForUpdates(manual = false)
        assertEquals(0, networkCalls.get())
        assertInstanceOf(AppUpdateState.Available::class.java, controller.state.value)

        // Letting restore finish transitions cleanly to ReadyToInstall without being aborted.
        ioDispatcher.scheduler.advanceUntilIdle()
        assertInstanceOf(AppUpdateState.ReadyToInstall::class.java, controller.state.value)
        assertEquals(release, (controller.state.value as AppUpdateState.ReadyToInstall).release)
    }

    @Test
    fun `manual check fails cleanly instead of throwing when latest json has over-long version`(@TempDir tempDir: File) {
        val ioDispatcher = StandardTestDispatcher()
        val validSha = "c".repeat(64)
        val overflowJson = """
            {
              "version": "99999999999999999999.0.0",
              "tag": "v99999999999999999999.0.0",
              "publishedAt": 1797000000000,
              "url": "https://tutti.sparkon.cn/workspace/android/Tutti-bad.apk",
              "size": 1024,
              "sha256": "$validSha"
            }
        """.trimIndent()
        val controller = buildController(
            updatesDir = tempDir,
            callFactory = FakeCallFactory { req ->
                Response.Builder()
                    .request(req)
                    .protocol(Protocol.HTTP_1_1)
                    .code(200)
                    .message("OK")
                    .body(overflowJson.toResponseBody("application/json".toMediaType()))
                    .build()
            },
            prefs = InMemoryUpdatePrefs(),
            foregroundHost = FakeUpdateForegroundHost(),
            ioDispatcher = ioDispatcher,
        )

        controller.checkForUpdates(manual = true)
        ioDispatcher.scheduler.advanceUntilIdle()

        assertInstanceOf(AppUpdateState.Failed::class.java, controller.state.value)
        assertNull(controller.availableRelease.value)
    }

    // --- Test fixtures ---

    @Test
    fun `download tap stages without installing after resume restart or permission grant`(@TempDir tempDir: File) {
        val bytes = ByteArray(8 * 1024) { 0x55 }
        val release = sampleRelease(version = "0.0.36", bytes = bytes)
        val prefs = InMemoryUpdatePrefs()
        var allowed = false
        var installed = 0
        var requests = 0
        fun coldStart() = buildController(
            updatesDir = tempDir,
            callFactory = FakeCallFactory { request ->
                requests++
                streamingResponse(request, bytes.inputStream(), bytes.size.toLong())
            },
            prefs = prefs,
            foregroundHost = FakeUpdateForegroundHost(),
            canInstallPackages = { allowed },
            launchInstaller = { _, _ ->
                installed++
                Result.success(Unit)
            },
            ioDispatcher = Dispatchers.Unconfined,
        )
        val first = coldStart()
        first.setAutomaticChecks(false)
        first.checkForUpdates()
        assertEquals(0, requests)
        first.downloadUpdate(release)
        assertInstanceOf(AppUpdateState.ReadyToInstall::class.java, first.state.value)
        first.onActivityResumed()
        val second = coldStart()
        assertFalse(second.automaticChecks.value)
        assertInstanceOf(AppUpdateState.ReadyToInstall::class.java, second.state.value)
        second.retryInstall()
        assertInstanceOf(AppUpdateState.NeedsInstallPermission::class.java, second.state.value)
        allowed = true
        second.onActivityResumed()
        assertInstanceOf(AppUpdateState.ReadyToInstall::class.java, second.state.value)
        assertEquals(0, installed)
        second.retryInstall()
        assertEquals(1, installed)
        assertEquals(1, requests)
    }

    private fun sampleRelease(version: String, bytes: ByteArray): AndroidReleaseInfo =
        AndroidReleaseInfo(
            version = version,
            tag = "v$version",
            publishedAtMs = 1_797_000_000_000L,
            url = "https://tutti.sparkon.cn/workspace/android/Tutti-$version.apk",
            sizeBytes = bytes.size.toLong(),
            sha256 = AppUpdateHelper.sha256Hex(bytes),
            notes = "## English\n- Foreground update download",
        )

    private fun buildController(
        updatesDir: File,
        callFactory: Call.Factory,
        prefs: AppUpdatePrefs,
        foregroundHost: UpdateDownloadForegroundHost,
        isAppInForeground: () -> Boolean = { true },
        canInstallPackages: () -> Boolean = { true },
        launchInstaller: (AndroidReleaseInfo, File) -> Result<Unit> = { _, _ -> Result.success(Unit) },
        currentVersion: String = "0.0.35",
        clockMs: () -> Long = { System.currentTimeMillis() },
        autoCleanupOnInit: Boolean = false,
        ioDispatcher: CoroutineDispatcher = Dispatchers.IO,
    ): AppUpdateController = AppUpdateController(
        updatesDir = updatesDir,
        latestUrl = AppUpdateHelper.DEFAULT_LATEST_URL,
        callFactoryProvider = { callFactory },
        mainDispatcher = UnconfinedTestDispatcher(),
        ioDispatcher = ioDispatcher,
        prefs = prefs,
        canInstallPackages = canInstallPackages,
        launchInstaller = launchInstaller,
        openPermissionSettingsAction = {},
        userAgentProvider = { "Tutti/$currentVersion (android; arm64_v8a)" },
        currentVersionProvider = { currentVersion },
        foregroundHost = foregroundHost,
        isAppInForeground = isAppInForeground,
        clockMs = clockMs,
        notificationThrottleIntervalMs = 500L,
        autoCleanupOnInit = autoCleanupOnInit,
        autoRestoreOnInit = true,
    )

    private fun jsonResponse(request: Request, release: AndroidReleaseInfo): Response {
        val json = """
            {
              "version": "${release.version}",
              "tag": "${release.tag}",
              "publishedAt": ${release.publishedAtMs},
              "url": "${release.url}",
              "size": ${release.sizeBytes},
              "sha256": "${release.sha256.orEmpty()}",
              "notes": "${release.notes.orEmpty().replace("\n", "\\n")}"
            }
        """.trimIndent()
        return Response.Builder()
            .request(request)
            .protocol(Protocol.HTTP_1_1)
            .code(200)
            .message("OK")
            .body(json.toResponseBody("application/json".toMediaType()))
            .build()
    }

    private fun streamingResponse(request: Request, stream: InputStream, contentLength: Long): Response {
        val body = object : ResponseBody() {
            override fun contentType() = "application/vnd.android.package-archive".toMediaType()
            override fun contentLength() = contentLength
            override fun source(): BufferedSource = stream.source().buffer()
        }
        return Response.Builder()
            .request(request)
            .protocol(Protocol.HTTP_1_1)
            .code(200)
            .message("OK")
            .body(body)
            .build()
    }

    private fun awaitCondition(timeoutMs: Long = 5_000L, predicate: () -> Boolean) {
        val deadline = System.nanoTime() + TimeUnit.MILLISECONDS.toNanos(timeoutMs)
        while (!predicate()) {
            assertTrue(System.nanoTime() < deadline, "Timed out waiting for condition")
            Thread.sleep(10L)
        }
    }

    private class InMemoryUpdatePrefs : AppUpdatePrefs {
        private val longs = mutableMapOf<String, Long>()
        private val strings = mutableMapOf<String, String>()

        @Synchronized
        override fun getLong(key: String, defaultValue: Long): Long = longs[key] ?: defaultValue

        @Synchronized
        override fun putLong(key: String, value: Long) {
            longs[key] = value
        }

        @Synchronized
        override fun getString(key: String, defaultValue: String?): String? = strings[key] ?: defaultValue

        @Synchronized
        override fun putString(key: String, value: String) {
            strings[key] = value
        }

        @Synchronized
        override fun remove(key: String) {
            longs.remove(key)
            strings.remove(key)
        }
    }

    private class FakeUpdateForegroundHost : UpdateDownloadForegroundHost {
        val starts = CopyOnWriteArrayList<Pair<Long, UpdateDownloadNotificationSnapshot>>()
        val updates = CopyOnWriteArrayList<Pair<Long, UpdateDownloadNotificationSnapshot>>()
        val resultNotifications = CopyOnWriteArrayList<UpdateResultNotification>()
        val stopCount = AtomicInteger(0)
        val resultCancelCount = AtomicInteger(0)
        private var timeoutListener: ((Long) -> Unit)? = null

        override fun setTimeoutListener(listener: ((generation: Long) -> Unit)?) {
            timeoutListener = listener
        }

        fun triggerTimeout(generation: Long) {
            timeoutListener?.invoke(generation)
        }

        override fun startDownload(generation: Long, snapshot: UpdateDownloadNotificationSnapshot): Boolean {
            starts.add(generation to snapshot)
            return true
        }

        override fun updateProgress(generation: Long, snapshot: UpdateDownloadNotificationSnapshot) {
            updates.add(generation to snapshot)
        }

        override fun stopDownload(generation: Long?) {
            stopCount.incrementAndGet()
        }

        override fun showResultNotification(result: UpdateResultNotification) {
            resultNotifications.add(result)
        }

        override fun cancelResultNotification() {
            resultCancelCount.incrementAndGet()
        }
    }

    private class FakeCallFactory(
        private val responder: (Request) -> Response,
    ) : Call.Factory {
        var onCallCreated: ((FakeCall) -> Unit)? = null

        override fun newCall(request: Request): Call =
            FakeCall(request, responder).also { onCallCreated?.invoke(it) }
    }

    private class FakeCall(
        private val req: Request,
        private val responder: (Request) -> Response,
    ) : Call {
        private val canceled = AtomicBoolean(false)
        private val executed = AtomicBoolean(false)

        override fun request(): Request = req

        override fun execute(): Response {
            executed.set(true)
            if (canceled.get()) throw IOException("Canceled")
            return responder(req)
        }

        override fun enqueue(responseCallback: Callback) {
            Executors.newSingleThreadExecutor().execute {
                try {
                    responseCallback.onResponse(this, execute())
                } catch (e: IOException) {
                    responseCallback.onFailure(this, e)
                }
            }
        }

        override fun cancel() {
            canceled.set(true)
        }

        override fun isExecuted(): Boolean = executed.get()
        override fun isCanceled(): Boolean = canceled.get()
        override fun timeout(): Timeout = Timeout.NONE
        override fun clone(): Call = FakeCall(req, responder)
    }

    private class ChunkedInputStream(
        private val data: ByteArray,
        private val chunkSize: Int,
        private val onChunk: () -> Unit,
    ) : InputStream() {
        private var pos = 0

        override fun read(): Int {
            if (pos >= data.size) return -1
            return data[pos++].toInt() and 0xFF
        }

        override fun read(b: ByteArray, off: Int, len: Int): Int {
            if (pos >= data.size) return -1
            val count = minOf(len, chunkSize, data.size - pos)
            System.arraycopy(data, pos, b, off, count)
            pos += count
            onChunk()
            return count
        }
    }

    private class GatedInputStream(
        private val data: ByteArray,
        private val splitAt: Int,
        private val onFirstPartRead: () -> Unit,
        private val releaseGate: CountDownLatch,
    ) : InputStream() {
        private var pos = 0
        private var firstPartDone = false

        override fun read(): Int {
            val single = ByteArray(1)
            val n = read(single, 0, 1)
            return if (n < 0) -1 else single[0].toInt() and 0xFF
        }

        override fun read(b: ByteArray, off: Int, len: Int): Int {
            if (pos >= data.size) return -1
            if (pos >= splitAt && !firstPartDone) {
                firstPartDone = true
                onFirstPartRead()
                releaseGate.await(5, TimeUnit.SECONDS)
            }
            val limit = if (pos < splitAt) splitAt else data.size
            val count = minOf(len, limit - pos)
            System.arraycopy(data, pos, b, off, count)
            pos += count
            return count
        }
    }
}
