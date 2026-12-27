package cn.sparkon.tutti.system

import android.content.ClipDescription
import android.os.Build
import androidx.biometric.BiometricManager
import androidx.biometric.BiometricPrompt
import androidx.compose.ui.text.input.KeyboardCapitalization
import androidx.compose.ui.text.input.KeyboardType
import androidx.core.app.NotificationCompat
import androidx.fragment.app.FragmentActivity
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.ExperimentalCoroutinesApi
import kotlinx.coroutines.async
import kotlinx.coroutines.test.UnconfinedTestDispatcher
import kotlinx.coroutines.test.resetMain
import kotlinx.coroutines.test.runCurrent
import kotlinx.coroutines.test.runTest
import kotlinx.coroutines.test.setMain
import org.junit.jupiter.api.AfterEach
import org.junit.jupiter.api.Assertions.assertEquals
import org.junit.jupiter.api.Assertions.assertFalse
import org.junit.jupiter.api.Assertions.assertNotNull
import org.junit.jupiter.api.Assertions.assertNull
import org.junit.jupiter.api.Assertions.assertTrue
import org.junit.jupiter.api.BeforeEach
import org.junit.jupiter.api.Test
import cn.sparkon.tutti.app.KettuStrings
import cn.sparkon.tutti.app.TypedAnswer
import cn.sparkon.tutti.ui.common.secretFieldKeyboardOptions
import cn.sparkon.tutti.widget.WidgetSessionItem
import cn.sparkon.tutti.widget.resolveWidgetSessionApproval

class AppLockAndPrivacyTest {

    private class FakeAppLockPrefs(
        private val booleans: MutableMap<String, Boolean> = mutableMapOf(),
        private val ints: MutableMap<String, Int> = mutableMapOf(),
    ) : AppLockPrefs {
        override fun getBoolean(key: String, defaultValue: Boolean): Boolean = booleans[key] ?: defaultValue
        override fun getInt(key: String, defaultValue: Int): Int = ints[key] ?: defaultValue
        override fun putBoolean(key: String, value: Boolean) {
            booleans[key] = value
        }
        override fun putInt(key: String, value: Int) {
            ints[key] = value
        }
    }

    private class FakePromptHost : PromptHost {
        private var alive = true
        private val destroyObservers = mutableListOf<() -> Unit>()

        override val activity: FragmentActivity? = null
        override fun isAlive(): Boolean = alive

        override fun observeDestroy(onDestroy: () -> Unit): () -> Unit {
            if (!alive) {
                onDestroy()
                return {}
            }
            destroyObservers += onDestroy
            return { destroyObservers.remove(onDestroy) }
        }

        fun destroy() {
            if (!alive) return
            alive = false
            val snapshot = destroyObservers.toList()
            destroyObservers.clear()
            snapshot.forEach { it() }
        }
    }

    private lateinit var savedLocale: String

    @BeforeEach
    fun setUp() {
        savedLocale = KettuStrings.currentLocale
        KettuStrings.currentLocale = "en"
        PendingWidgetApprovalCache.clear()
    }

    @AfterEach
    fun tearDown() {
        KettuStrings.currentLocale = savedLocale
        PendingWidgetApprovalCache.clear()
    }

    @Test
    fun `classifies biometric availability with credential fallback and non-enrolled states`() {
        assertEquals(
            BiometricAvailability.READY_BIOMETRIC_OR_CREDENTIAL,
            classifyBiometricAvailability(
                combinedStatus = BiometricManager.BIOMETRIC_SUCCESS,
                credentialStatus = BiometricManager.BIOMETRIC_SUCCESS,
                isDeviceSecure = true,
            ),
        )
        assertEquals(
            BiometricAvailability.READY_DEVICE_CREDENTIAL_ONLY,
            classifyBiometricAvailability(
                combinedStatus = BiometricManager.BIOMETRIC_ERROR_HW_UNAVAILABLE,
                credentialStatus = BiometricManager.BIOMETRIC_SUCCESS,
                isDeviceSecure = true,
            ),
        )
        assertEquals(
            BiometricAvailability.NOT_ENROLLED,
            classifyBiometricAvailability(
                combinedStatus = BiometricManager.BIOMETRIC_ERROR_NONE_ENROLLED,
                credentialStatus = BiometricManager.BIOMETRIC_ERROR_NONE_ENROLLED,
                isDeviceSecure = false,
            ),
        )
        assertEquals(
            BiometricAvailability.NOT_ENROLLED,
            classifyBiometricAvailability(
                combinedStatus = BiometricManager.BIOMETRIC_ERROR_NO_HARDWARE,
                credentialStatus = BiometricManager.BIOMETRIC_ERROR_UNSUPPORTED,
                isDeviceSecure = false,
            ),
        )
        assertEquals(
            BiometricAvailability.UNAVAILABLE,
            classifyBiometricAvailability(
                combinedStatus = BiometricManager.BIOMETRIC_ERROR_HW_UNAVAILABLE,
                credentialStatus = BiometricManager.BIOMETRIC_ERROR_HW_UNAVAILABLE,
                isDeviceSecure = true,
            ),
        )
    }

    @Test
    fun `classifies biometric prompt errors into cancelled, unavailable, and failed outcomes`() {
        assertEquals(
            BiometricAuthOutcome.Cancelled,
            classifyBiometricError(BiometricPrompt.ERROR_USER_CANCELED, "Cancelled"),
        )
        assertEquals(
            BiometricAuthOutcome.Cancelled,
            classifyBiometricError(BiometricPrompt.ERROR_NEGATIVE_BUTTON, "Cancel"),
        )
        assertEquals(
            BiometricAuthOutcome.Cancelled,
            classifyBiometricError(BiometricPrompt.ERROR_CANCELED, "System cancel"),
        )
        assertEquals(
            BiometricAuthOutcome.Unavailable(needsDeviceSetup = true),
            classifyBiometricError(BiometricPrompt.ERROR_NO_DEVICE_CREDENTIAL, "No screen lock"),
        )
        assertEquals(
            BiometricAuthOutcome.Unavailable(needsDeviceSetup = true),
            classifyBiometricError(BiometricPrompt.ERROR_NO_BIOMETRICS, "No biometrics"),
        )
        assertEquals(
            BiometricAuthOutcome.Failed(BiometricPrompt.ERROR_LOCKOUT, "Too many attempts"),
            classifyBiometricError(BiometricPrompt.ERROR_LOCKOUT, "  Too many attempts  "),
        )
    }

    @Test
    fun `app lock stays locked and reports setup notice when device authentication is unavailable`() {
        var nextOutcome: BiometricAuthOutcome = BiometricAuthOutcome.Unavailable(needsDeviceSetup = true)
        val controller = AppLockController(
            prefs = FakeAppLockPrefs(mutableMapOf(AppLockController.KEY_LOCK_APP to true)),
            authenticateOutcome = { _, _, _, onResult -> onResult(nextOutcome) },
        )

        assertTrue(controller.locked.value)
        var unlockedCalls = 0

        controller.unlockInternal(null, "Unlock Kettu") { unlockedCalls += 1 }
        assertTrue(controller.locked.value)
        assertEquals(0, unlockedCalls)
        val setupFailure = controller.lockFailure.value
        assertNotNull(setupFailure)
        assertTrue(setupFailure!!.needsDeviceSetup)
        assertTrue(setupFailure.message.contains("Android settings"))

        nextOutcome = BiometricAuthOutcome.Failed(BiometricPrompt.ERROR_LOCKOUT, "Too many attempts")
        controller.unlockInternal(null, "Unlock Kettu") { unlockedCalls += 1 }
        assertTrue(controller.locked.value)
        assertEquals(0, unlockedCalls)
        assertEquals("Too many attempts", controller.lockFailure.value?.message)
        assertFalse(controller.lockFailure.value?.needsDeviceSetup == true)

        nextOutcome = BiometricAuthOutcome.Cancelled
        controller.unlockInternal(null, "Unlock Kettu") { unlockedCalls += 1 }
        assertTrue(controller.locked.value)
        assertNull(controller.lockFailure.value)

        nextOutcome = BiometricAuthOutcome.Confirmed
        controller.unlockInternal(null, "Unlock Kettu") { unlockedCalls += 1 }
        assertFalse(controller.locked.value)
        assertNull(controller.lockFailure.value)
        assertEquals(1, unlockedCalls)
    }

    @OptIn(ExperimentalCoroutinesApi::class)
    @Test
    fun `terminal unlock, approval verification, and full-access verification fail closed when unavailable`() = runTest {
        Dispatchers.setMain(UnconfinedTestDispatcher(testScheduler))
        try {
            var now = 1_000L
            var nextOutcome: BiometricAuthOutcome = BiometricAuthOutcome.Unavailable(needsDeviceSetup = true)
            val controller = AppLockController(
                prefs = FakeAppLockPrefs(
                    mutableMapOf(
                        AppLockController.KEY_CONFIRM_APPROVALS to true,
                        AppLockController.KEY_CONFIRM_FULL_ACCESS to true,
                    ),
                ),
                authenticateOutcome = { _, _, _, onResult -> onResult(nextOutcome) },
                nowMs = { now },
                resolvePromptHost = { FakePromptHost() },
            )
            val reportedFailures = mutableListOf<AppLockFailure>()
            controller.onAuthFailure = { reportedFailures += it }

            assertFalse(controller.mayAllow())
            assertFalse(controller.mayChooseFullAccess())
            assertEquals(2, reportedFailures.size)
            assertTrue(reportedFailures.all { it.needsDeviceSetup })

            controller.onLeaveTerminal()
            now += 6 * 60_000L
            assertTrue(controller.isTerminalLocked())

            var terminalUnlocked = false
            var localFailure: AppLockFailure? = null
            controller.unlockTerminalInternal(
                host = null,
                title = "Unlock terminal",
                onFailure = { localFailure = it },
            ) {
                terminalUnlocked = true
            }
            assertFalse(terminalUnlocked)
            assertTrue(controller.isTerminalLocked())
            assertTrue(localFailure?.needsDeviceSetup == true)
            assertEquals(3, reportedFailures.size)

            var sensitiveOutcome: BiometricAuthOutcome? = null
            controller.confirmSensitiveActionOutcomeInternal(null, "Confirm") { sensitiveOutcome = it }
            assertEquals(BiometricAuthOutcome.Unavailable(needsDeviceSetup = true), sensitiveOutcome)

            nextOutcome = BiometricAuthOutcome.Confirmed
            assertTrue(controller.mayAllow())
            assertTrue(controller.mayChooseFullAccess())
            controller.unlockTerminalInternal(null, "Unlock terminal") { terminalUnlocked = true }
            assertTrue(terminalUnlocked)
            assertFalse(controller.isTerminalLocked())
        } finally {
            Dispatchers.resetMain()
        }
    }

    @Test
    fun `background covers an unlocked app and cancels a pending approval before its late response`() {
        var now = 1_000L
        val host = FakePromptHost()
        val callbacks = mutableListOf<(BiometricAuthOutcome) -> Unit>()
        val controller = AppLockController(
            prefs = FakeAppLockPrefs(
                mutableMapOf(AppLockController.KEY_LOCK_APP to true),
                mutableMapOf(AppLockController.KEY_LOCK_DELAY_SECONDS to 2),
            ),
            authenticateOutcome = { _, _, _, onResult -> callbacks += onResult },
            nowMs = { now },
        )
        controller.unlockInternal(host, "Unlock")
        callbacks.single()(BiometricAuthOutcome.Confirmed)
        assertFalse(controller.locked.value)
        val results = mutableListOf<BiometricAuthOutcome>()
        controller.confirmSensitiveActionOutcomeInternal(host, "Approve") { results += it }
        assertEquals(2, callbacks.size)
        controller.onEnterBackground()
        assertTrue(controller.obscured.value)
        assertEquals(listOf(BiometricAuthOutcome.Cancelled), results)
        now += 2_001L
        controller.onEnterForeground()
        assertTrue(controller.locked.value)
        assertFalse(controller.obscured.value)
        callbacks.last()(BiometricAuthOutcome.Confirmed)
        assertTrue(controller.locked.value)
        assertEquals(listOf(BiometricAuthOutcome.Cancelled), results)
    }

    @Test
    fun `repeated lifecycle events preserve the first departure and consume it only once`() {
        var now = 0L
        val controller = AppLockController(
            prefs = FakeAppLockPrefs(
                mutableMapOf(AppLockController.KEY_LOCK_APP to true),
                mutableMapOf(AppLockController.KEY_LOCK_DELAY_SECONDS to 2),
            ),
            authenticateOutcome = { _, _, _, onResult -> onResult(BiometricAuthOutcome.Confirmed) },
            nowMs = { now },
        )
        controller.unlockInternal(null, "Unlock")
        controller.onEnterBackground()
        now += 1_500L
        controller.onEnterBackground()
        now += 500L
        controller.onEnterForeground()
        assertTrue(controller.locked.value)
        controller.unlockInternal(null, "Unlock")
        now += 3_000L
        controller.onEnterForeground()
        assertFalse(controller.locked.value)
        controller.onEnterBackground()
        now += 1_999L
        controller.onEnterForeground()
        assertFalse(controller.locked.value)
        assertFalse(controller.obscured.value)
    }

    @Test
    fun `two unlock taps with a live prompt show the prompt only once`() {
        val host = FakePromptHost()
        val callbacks = mutableListOf<(BiometricAuthOutcome) -> Unit>()
        val controller = AppLockController(
            prefs = FakeAppLockPrefs(mutableMapOf(AppLockController.KEY_LOCK_APP to true)),
            authenticateOutcome = { _, _, _, onResult -> callbacks += onResult },
        )

        var unlocked = 0
        controller.unlockInternal(host, "Unlock Kettu") { unlocked += 1 }
        controller.unlockInternal(host, "Unlock Kettu") { unlocked += 1 }

        assertEquals(1, callbacks.size)
        assertTrue(controller.locked.value)

        callbacks[0](BiometricAuthOutcome.Confirmed)
        assertFalse(controller.locked.value)
        assertEquals(1, unlocked)
    }

    @Test
    fun `destroyed prompt activity clears stale lock state so a new prompt shows and background timing works`() {
        var now = 1_000L
        val firstHost = FakePromptHost()
        val secondHost = FakePromptHost()
        val callbacks = mutableListOf<(BiometricAuthOutcome) -> Unit>()
        val controller = AppLockController(
            prefs = FakeAppLockPrefs(
                mutableMapOf(AppLockController.KEY_LOCK_APP to true),
                mutableMapOf(AppLockController.KEY_LOCK_DELAY_SECONDS to 0),
            ),
            authenticateOutcome = { _, _, _, onResult -> callbacks += onResult },
            nowMs = { now },
        )

        // First prompt starts on firstHost; while live, onEnterBackground skips obscuring.
        var firstUnlocked = 0
        controller.unlockInternal(firstHost, "Unlock Kettu") { firstUnlocked += 1 }
        assertEquals(1, callbacks.size)
        controller.onEnterBackground()
        assertFalse(controller.obscured.value)

        // Activity is destroyed without ever delivering the first prompt callback.
        firstHost.destroy()

        // Background transitions now record time and obscure normally again.
        controller.onEnterBackground()
        assertTrue(controller.obscured.value)
        controller.onEnterForeground()
        assertFalse(controller.obscured.value)

        // Unlocking again on the recreated activity launches a fresh prompt.
        var secondUnlocked = 0
        controller.unlockInternal(secondHost, "Unlock Kettu") { secondUnlocked += 1 }
        assertEquals(2, callbacks.size)

        // A late callback from the first prompt must not clear the second prompt or unlock.
        callbacks[0](BiometricAuthOutcome.Confirmed)
        assertTrue(controller.locked.value)
        assertEquals(0, firstUnlocked)
        assertEquals(0, secondUnlocked)

        // The second prompt is still active, so a duplicate tap on secondHost does not show a third prompt.
        controller.unlockInternal(secondHost, "Unlock Kettu") { secondUnlocked += 1 }
        assertEquals(2, callbacks.size)

        // Late failure from the first prompt also does nothing.
        callbacks[0](BiometricAuthOutcome.Failed(BiometricPrompt.ERROR_LOCKOUT, "Stale error"))
        assertNull(controller.lockFailure.value)

        // Completing the second prompt unlocks cleanly.
        callbacks[1](BiometricAuthOutcome.Confirmed)
        assertFalse(controller.locked.value)
        assertEquals(1, secondUnlocked)
    }

    @Test
    fun `confirmSensitiveAction clears stale prompt on host destroy and ignores late callbacks`() {
        val firstHost = FakePromptHost()
        val secondHost = FakePromptHost()
        val callbacks = mutableListOf<(BiometricAuthOutcome) -> Unit>()
        val controller = AppLockController(
            prefs = FakeAppLockPrefs(),
            authenticateOutcome = { _, _, _, onResult -> callbacks += onResult },
        )

        val firstOutcomes = mutableListOf<BiometricAuthOutcome>()
        controller.confirmSensitiveActionOutcomeInternal(firstHost, "Approve") { firstOutcomes += it }
        assertEquals(1, callbacks.size)

        // Duplicate call while live prompt is up returns Cancelled without showing a second prompt.
        val duplicateOutcomes = mutableListOf<BiometricAuthOutcome>()
        controller.confirmSensitiveActionOutcomeInternal(firstHost, "Approve") { duplicateOutcomes += it }
        assertEquals(1, callbacks.size)
        assertEquals(listOf(BiometricAuthOutcome.Cancelled), duplicateOutcomes)

        // Destroying firstHost abandons the pending prompt with Cancelled.
        firstHost.destroy()
        assertEquals(listOf(BiometricAuthOutcome.Cancelled), firstOutcomes)

        // A fresh prompt starts on secondHost and ignores any late callback from firstHost.
        val secondOutcomes = mutableListOf<BiometricAuthOutcome>()
        controller.confirmSensitiveActionOutcomeInternal(secondHost, "Approve") { secondOutcomes += it }
        assertEquals(2, callbacks.size)

        callbacks[0](BiometricAuthOutcome.Confirmed)
        assertEquals(listOf(BiometricAuthOutcome.Cancelled), firstOutcomes)
        assertTrue(secondOutcomes.isEmpty())

        callbacks[1](BiometricAuthOutcome.Confirmed)
        assertEquals(listOf(BiometricAuthOutcome.Confirmed), secondOutcomes)
    }

    @OptIn(ExperimentalCoroutinesApi::class)
    @Test
    fun `verify releases mutex when prompt activity is destroyed so waiting callers do not hang`() = runTest {
        Dispatchers.setMain(UnconfinedTestDispatcher(testScheduler))
        try {
            val firstHost = FakePromptHost()
            val secondHost = FakePromptHost()
            var currentHost: PromptHost = firstHost
            val callbacks = mutableListOf<(BiometricAuthOutcome) -> Unit>()
            val controller = AppLockController(
                prefs = FakeAppLockPrefs(mutableMapOf(AppLockController.KEY_CONFIRM_APPROVALS to true)),
                authenticateOutcome = { _, _, _, onResult -> callbacks += onResult },
                resolvePromptHost = { currentHost },
            )

            val firstCall = async { controller.mayAllow() }
            val secondCall = async { controller.mayAllow() }
            runCurrent()
            assertEquals(1, callbacks.size)

            // Activity recreation replaces the host and destroys firstHost while firstCall is suspended.
            currentHost = secondHost
            firstHost.destroy()
            runCurrent()

            assertFalse(firstCall.await())
            // Waiting caller acquired the mutex and started a new prompt on secondHost.
            assertEquals(2, callbacks.size)

            // Late callback from firstHost must not affect secondCall.
            callbacks[0](BiometricAuthOutcome.Cancelled)
            runCurrent()
            assertFalse(secondCall.isCompleted)

            callbacks[1](BiometricAuthOutcome.Confirmed)
            runCurrent()
            assertTrue(secondCall.await())
        } finally {
            Dispatchers.resetMain()
        }
    }

    @Test
    fun `external allow actions share one lock check across notifications, widgets, and receivers`() {
        assertFalse(requiresUnlockToAllowExternally(lockApp = false, confirmApprovals = false))
        assertTrue(requiresUnlockToAllowExternally(lockApp = true, confirmApprovals = false))
        assertTrue(requiresUnlockToAllowExternally(lockApp = false, confirmApprovals = true))
        assertTrue(requiresUnlockToAllowExternally(lockApp = true, confirmApprovals = true))

        assertTrue(shouldBlockExternalAllow(allow = true, requiresUnlockToAllowExternally = true))
        assertFalse(shouldBlockExternalAllow(allow = false, requiresUnlockToAllowExternally = true))
        assertFalse(shouldBlockExternalAllow(allow = true, requiresUnlockToAllowExternally = false))

        val controller = AppLockController(prefs = FakeAppLockPrefs())
        assertFalse(controller.requiresUnlockToAllowExternally)
        controller.setLockApp(true)
        assertTrue(controller.requiresUnlockToAllowExternally)
        controller.setLockApp(false)
        assertFalse(controller.requiresUnlockToAllowExternally)
        controller.setConfirmApprovals(true)
        assertTrue(controller.requiresUnlockToAllowExternally)
    }

    @Test
    fun `widget approval hides allow once when app lock is on and redacts waiting summary when lock-screen details are off`() {
        PendingWidgetApprovalCache.put(
            CachedPendingApproval(
                hostId = "h1",
                sessionId = "s1",
                requestId = "req-1",
                allowOptionId = "allow-1",
                summary = "Run pnpm test",
                requireBiometricForAllow = false,
            ),
        )
        val item = WidgetSessionItem(
            title = "Build check",
            hostName = "Studio",
            waiting = true,
            hostId = "h1",
            sessionId = "s1",
            summary = "Run pnpm test",
            requestId = "req-1",
            allowOptionId = "allow-1",
            requireBiometricForAllow = false,
            redacted = false,
        )

        val unlocked = resolveWidgetSessionApproval(
            item = item,
            externalAllowRequiresUnlock = false,
            showLockScreenDetails = true,
        )
        assertTrue(unlocked.canQuickAllowOnce)
        assertEquals("Run pnpm test", unlocked.summary)

        val appLocked = resolveWidgetSessionApproval(
            item = item,
            externalAllowRequiresUnlock = true,
            showLockScreenDetails = true,
        )
        assertFalse(appLocked.canQuickAllowOnce)
        assertNull(appLocked.allowOptionId)
        assertTrue(appLocked.requireBiometricForAllow)
        assertTrue(appLocked.canQuickDeny)

        val redactedBySetting = resolveWidgetSessionApproval(
            item = item,
            externalAllowRequiresUnlock = false,
            showLockScreenDetails = false,
        )
        assertFalse(redactedBySetting.canQuickAllowOnce)
        assertNull(redactedBySetting.allowOptionId)
        assertTrue(redactedBySetting.redacted)
        assertEquals("Waiting for your answer", redactedBySetting.summary)

        val redactedBySnapshot = resolveWidgetSessionApproval(
            item = item.copy(summary = "", allowOptionId = null, redacted = true),
            externalAllowRequiresUnlock = false,
            showLockScreenDetails = true,
        )
        assertFalse(redactedBySnapshot.canQuickAllowOnce)
        assertNull(redactedBySnapshot.allowOptionId)
        assertEquals("Waiting for your answer", redactedBySnapshot.summary)
    }

    @Test
    fun `answer-not-sent and unused typed-answer notifications stay private and redact body when lock-screen details are hidden`() {
        val visible = resolveAnswerNoticeDisplay(
            title = "Your answer wasn't sent",
            detailBody = "Studio didn't get it. You wrote: secret token",
            showLockScreenDetails = true,
        )
        assertEquals(NotificationCompat.VISIBILITY_PRIVATE, visible.visibility)
        assertEquals("Studio didn't get it. You wrote: secret token", visible.body)
        assertEquals("Activity on your computer", visible.publicBody)

        val hidden = resolveAnswerNoticeDisplay(
            title = "Your answer wasn't sent",
            detailBody = "Studio didn't get it. You wrote: secret token",
            showLockScreenDetails = false,
        )
        assertEquals(NotificationCompat.VISIBILITY_PRIVATE, hidden.visibility)
        assertEquals("Activity on your computer", hidden.body)
        assertEquals("Activity on your computer", hidden.publicBody)

        val typed = TypedAnswer(text = "my-secret-reply", why = TypedAnswer.Unused.NOT_RECEIVED, computerName = "Studio")
        val hiddenTyped = resolveAnswerNoticeDisplay(
            title = typed.title,
            detailBody = typed.body,
            showLockScreenDetails = false,
        )
        assertFalse(hiddenTyped.body.contains("my-secret-reply"))
        assertFalse(hiddenTyped.publicBody.contains("my-secret-reply"))
        assertEquals(NotificationCompat.VISIBILITY_PRIVATE, hiddenTyped.visibility)
    }

    @Test
    fun `sensitive clipboard extra key matches Android sensitive constant across API levels`() {
        assertEquals("android.content.extra.IS_SENSITIVE", CLIPBOARD_EXTRA_IS_SENSITIVE)
        assertEquals(CLIPBOARD_EXTRA_IS_SENSITIVE, sensitiveClipboardExtraKey(Build.VERSION_CODES.O))
        assertEquals(CLIPBOARD_EXTRA_IS_SENSITIVE, sensitiveClipboardExtraKey(Build.VERSION_CODES.S))
        assertEquals(ClipDescription.EXTRA_IS_SENSITIVE, sensitiveClipboardExtraKey(Build.VERSION_CODES.TIRAMISU))
    }

    @Test
    fun `secret keyboard options request password keyboard without autocorrect or capitalization`() {
        val secretOpts = secretFieldKeyboardOptions(secret = true)
        assertEquals(KeyboardType.Password, secretOpts.keyboardType)
        assertEquals(false, secretOpts.autoCorrectEnabled)
        assertEquals(KeyboardCapitalization.None, secretOpts.capitalization)

        val plainOpts = secretFieldKeyboardOptions(secret = false, fallbackType = KeyboardType.Number)
        assertEquals(KeyboardType.Number, plainOpts.keyboardType)
    }
}
