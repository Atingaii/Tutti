package cn.sparkon.tutti.system

import android.content.ComponentName
import android.content.Context
import android.content.pm.PackageManager
import android.os.Build
import android.security.keystore.KeyGenParameterSpec
import android.security.keystore.KeyProperties
import android.util.Base64
import androidx.biometric.BiometricManager
import androidx.biometric.BiometricPrompt
import androidx.core.content.ContextCompat
import androidx.fragment.app.FragmentActivity
import androidx.lifecycle.Lifecycle
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.suspendCancellableCoroutine
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock
import kotlinx.coroutines.withContext
import kotlinx.serialization.json.buildJsonObject
import kotlinx.serialization.json.put
import cn.sparkon.tutti.BuildConfig
import cn.sparkon.tutti.app.KettuStrings
import java.io.ByteArrayOutputStream
import java.io.File
import java.lang.ref.WeakReference
import java.security.KeyStore
import java.text.SimpleDateFormat
import java.util.Date
import java.util.Locale
import java.util.zip.ZipEntry
import java.util.zip.ZipOutputStream
import javax.crypto.Cipher
import javax.crypto.KeyGenerator
import javax.crypto.SecretKey
import javax.crypto.spec.GCMParameterSpec
import kotlin.coroutines.resume

/**
 * 基于 AndroidKeyStore 的硬件隔离安全存储（AES-256-GCM 封装设备私钥与 OAuth 刷新令牌）。
 * 密钥永不导出，且 AndroidManifest 已设置 allowBackup="false"，不随云备份流向其他设备。
 */
class AndroidSecureStore(private val context: Context) {
    private val alias = "cn.sparkon.tutti.master_key.v1"
    private val prefs = context.getSharedPreferences("kettu_secure_vault", Context.MODE_PRIVATE)
    private val lock = Any()

    /**
     * 获取或创建硬件隔离 AES-256-GCM 主密钥。
     * - 仅在 KeyStore 明确不存在该别名时才生成新密钥；
     * - [recreateIfPermanentlyBroken] 仅在写入新凭据时设为 true：若旧密钥因系统 OTA/TEE 异常永久损坏，
     *   允许受控删除旧别名并重建，防止用户永远无法重新登录（读取场景严禁删旧密钥）。
     */
    private fun masterKey(recreateIfPermanentlyBroken: Boolean = false): SecretKey {
        val ks = KeyStore.getInstance("AndroidKeyStore").apply { load(null) }
        if (ks.containsAlias(alias)) {
            val existing = try {
                ks.getKey(alias, null) as? SecretKey
            } catch (e: Throwable) {
                if (recreateIfPermanentlyBroken && isPermanentKeyCorruption(e)) {
                    resetBrokenMasterKey(ks)
                    null
                } else {
                    throw e
                }
            }
            if (existing != null) return existing
            if (recreateIfPermanentlyBroken) {
                resetBrokenMasterKey(ks)
            } else {
                throw IllegalStateException("AndroidKeyStore alias $alias exists but returned null key")
            }
        }
        return generateMasterKey()
    }

    /**
     * 主密钥确认永久损坏时，连同依赖旧主密钥的密文一并清理后再重建，
     * 避免新密钥写好账号后，同 vault 里残留的旧 `device-key` 密文在后续读取时持续抛出 AEADBadTagException。
     */
    private fun resetBrokenMasterKey(ks: KeyStore) {
        runCatching { ks.deleteEntry(alias) }
        runCatching { prefs.edit().clear().commit() }
    }

    private fun generateMasterKey(): SecretKey {
        val gen = KeyGenerator.getInstance(KeyProperties.KEY_ALGORITHM_AES, "AndroidKeyStore")
        val spec = KeyGenParameterSpec.Builder(
            alias,
            KeyProperties.PURPOSE_ENCRYPT or KeyProperties.PURPOSE_DECRYPT,
        )
            .setBlockModes(KeyProperties.BLOCK_MODE_GCM)
            .setEncryptionPaddings(KeyProperties.ENCRYPTION_PADDING_NONE)
            .setKeySize(256)
            .build()
        gen.init(spec)
        return gen.generateKey()
    }

    private fun isPermanentKeyCorruption(error: Throwable): Boolean =
        error is android.security.keystore.KeyPermanentlyInvalidatedException ||
            error is java.security.UnrecoverableKeyException ||
            error is java.security.InvalidKeyException

    /**
     * 加密并同步落盘（commit），确保函数返回时刷新令牌与私钥已完整刷入闪存，
     * 避免切后台被系统回收或应用内覆盖更新 SIGKILL 时丢盘导致 refresh_token_reused 掉登录。
     * 若检测到旧主密钥永久损坏，自动重建主密钥一次完成自愈写入，避免陷入永久无法登录死锁。
     */
    fun putBytes(key: String, plain: ByteArray) = synchronized(lock) {
        var lastError: Throwable? = null
        for (attempt in 0 until 2) {
            try {
                val keyObj = masterKey(recreateIfPermanentlyBroken = attempt > 0)
                val cipher = Cipher.getInstance("AES/GCM/NoPadding")
                cipher.init(Cipher.ENCRYPT_MODE, keyObj)
                val iv = cipher.iv
                val ciphertext = cipher.doFinal(plain)
                val combined = ByteArray(1 + iv.size + ciphertext.size)
                combined[0] = iv.size.toByte()
                System.arraycopy(iv, 0, combined, 1, iv.size)
                System.arraycopy(ciphertext, 0, combined, 1 + iv.size, ciphertext.size)
                val encoded = Base64.encodeToString(combined, Base64.NO_WRAP)
                val ok = prefs.edit().putString(key, encoded).commit()
                if (!ok) {
                    throw java.io.IOException("SharedPreferences commit failed for secure key: $key")
                }
                return@synchronized
            } catch (e: Throwable) {
                lastError = e
                if (attempt == 0) {
                    if (isPermanentKeyCorruption(e)) {
                        runCatching {
                            val ks = KeyStore.getInstance("AndroidKeyStore").apply { load(null) }
                            resetBrokenMasterKey(ks)
                        }
                    } else {
                        try {
                            Thread.sleep(30L)
                        } catch (_: InterruptedException) {
                            Thread.currentThread().interrupt()
                            break
                        }
                    }
                }
            }
        }
        throw IllegalStateException("AndroidSecureStore write failed for key: $key", lastError)
    }

    /**
     * 读取并解密安全条目：
     * - 仅当存储中确实不存在该 key 时返回 `null`；
     * - 若密文存在但 KeyStore 遭遇瞬态故障，单层短重试 2 次后向上抛异常（绝不伪装成 `null`），
     *   防止 `DeviceKeyStore` 误判“无私钥”而生成新私钥覆写原设备私钥；
     * - 对确定性密文损坏（`AEADBadTagException`）立即快速失败不盲目休眠阻塞主线程。
     */
    fun getBytes(key: String): ByteArray? = synchronized(lock) {
        if (!prefs.contains(key)) return@synchronized null
        val raw = prefs.getString(key, null) ?: return@synchronized null
        val combined = try {
            Base64.decode(raw, Base64.NO_WRAP)
        } catch (e: Throwable) {
            throw IllegalStateException("Corrupted base64 in AndroidSecureStore for key: $key", e)
        }
        if (combined.size < 2) {
            throw IllegalStateException("Truncated payload in AndroidSecureStore for key: $key")
        }
        val ivLen = combined[0].toInt() and 0xFF
        if (ivLen <= 0 || 1 + ivLen >= combined.size) {
            throw IllegalStateException("Invalid IV length in AndroidSecureStore for key: $key")
        }
        val iv = combined.copyOfRange(1, 1 + ivLen)
        val ct = combined.copyOfRange(1 + ivLen, combined.size)

        var lastError: Throwable? = null
        for (attempt in 0 until 2) {
            try {
                val cipher = Cipher.getInstance("AES/GCM/NoPadding")
                cipher.init(Cipher.DECRYPT_MODE, masterKey(recreateIfPermanentlyBroken = false), GCMParameterSpec(128, iv))
                return@synchronized cipher.doFinal(ct)
            } catch (e: javax.crypto.AEADBadTagException) {
                throw IllegalStateException("AEAD authentication failed for key: $key", e)
            } catch (e: Throwable) {
                lastError = e
                if (isPermanentKeyCorruption(e)) {
                    throw IllegalStateException("Master key permanently corrupted for key: $key", e)
                }
                if (attempt == 0) {
                    try {
                        Thread.sleep(30L)
                    } catch (_: InterruptedException) {
                        Thread.currentThread().interrupt()
                        break
                    }
                }
            }
        }
        throw IllegalStateException("AndroidSecureStore read failed for key: $key", lastError)
    }

    fun putString(key: String, value: String?) {
        if (value == null) remove(key)
        else putBytes(key, value.toByteArray(Charsets.UTF_8))
    }

    fun getString(key: String): String? = runCatching { getBytes(key)?.toString(Charsets.UTF_8) }.getOrNull()

    fun remove(key: String) = synchronized(lock) {
        prefs.edit().remove(key).commit()
        Unit
    }
}

/** 生物识别与锁屏凭据辅助封装（支持指纹、人脸与设备锁屏密码回退）。 */
object BiometricHelper {
    private const val ALLOWED =
        BiometricManager.Authenticators.BIOMETRIC_STRONG or
            BiometricManager.Authenticators.BIOMETRIC_WEAK or
            BiometricManager.Authenticators.DEVICE_CREDENTIAL

    fun isAvailable(context: Context): Boolean {
        val status = BiometricManager.from(context).canAuthenticate(ALLOWED)
        return status == BiometricManager.BIOMETRIC_SUCCESS
    }

    fun authenticate(
        activity: FragmentActivity,
        title: String,
        subtitle: String? = null,
        onResult: (Boolean) -> Unit,
    ) {
        if (!isAvailable(activity)) {
            onResult(true)
            return
        }
        val executor = ContextCompat.getMainExecutor(activity)
        val prompt = BiometricPrompt(
            activity,
            executor,
            object : BiometricPrompt.AuthenticationCallback() {
                override fun onAuthenticationSucceeded(result: BiometricPrompt.AuthenticationResult) {
                    onResult(true)
                }

                override fun onAuthenticationError(errorCode: Int, errString: CharSequence) {
                    onResult(false)
                }

                override fun onAuthenticationFailed() {
                    // 单次识别失败由系统弹窗继续提示重试，不立即结束流程
                }
            },
        )
        val info = BiometricPrompt.PromptInfo.Builder()
            .setTitle(title)
            .apply { if (!subtitle.isNullOrBlank()) setSubtitle(subtitle) }
            .setAllowedAuthenticators(ALLOWED)
            .build()
        prompt.authenticate(info)
    }
}

/** Selectable launcher app icon variants across the Classic and Origami sets. */
enum class KettuAppIcon(
    val key: String,
    val label: String,
    val aliasName: String,
    val isOrigami: Boolean = false,
) {
    Default("kettu", "Tutti", "cn.sparkon.tutti.launcher.DefaultIcon"),
    Ink("ink", "Ink", "cn.sparkon.tutti.launcher.InkIcon"),
    Paper("paper", "Paper", "cn.sparkon.tutti.launcher.PaperIcon"),
    OrangeFlat("orange-flat", "Orange Flat", "cn.sparkon.tutti.launcher.OrangeFlatIcon"),
    InkSheets("ink-sheets", "Ink Sheets", "cn.sparkon.tutti.launcher.InkSheetsIcon"),
    PaperSheets("paper-sheets", "Paper Sheets", "cn.sparkon.tutti.launcher.PaperSheetsIcon"),
    OrigamiKettu("origami-kettu", "Origami Tutti", "cn.sparkon.tutti.launcher.OrigamiKettuIcon", true),
    OrigamiWarm("origami-warm", "Origami Warm", "cn.sparkon.tutti.launcher.OrigamiWarmIcon", true),
    OrigamiOrange("origami-orange", "Origami Orange", "cn.sparkon.tutti.launcher.OrigamiOrangeIcon", true),
    OrigamiInk("origami-ink", "Origami Ink", "cn.sparkon.tutti.launcher.OrigamiInkIcon", true),
    OrigamiPaper("origami-paper", "Origami Paper", "cn.sparkon.tutti.launcher.OrigamiPaperIcon", true),
    OrigamiNight("origami-night", "Origami Night", "cn.sparkon.tutti.launcher.OrigamiNightIcon", true),
    OrigamiSage("origami-sage", "Origami Sage", "cn.sparkon.tutti.launcher.OrigamiSageIcon", true),
    OrigamiIndigo("origami-indigo", "Origami Indigo", "cn.sparkon.tutti.launcher.OrigamiIndigoIcon", true),
    OrigamiRose("origami-rose", "Origami Rose", "cn.sparkon.tutti.launcher.OrigamiRoseIcon", true);

    companion object {
        val classicEntries: List<KettuAppIcon> = entries.filterNot { it.isOrigami }
        val origamiEntries: List<KettuAppIcon> = entries.filter { it.isOrigami }

        fun fromKey(key: String?): KettuAppIcon = entries.firstOrNull { it.key == key } ?: Default
    }
}

object AppIconSwitcher {
    fun current(context: Context): KettuAppIcon {
        val pm = context.packageManager
        return KettuAppIcon.entries.firstOrNull { icon ->
            val state = pm.getComponentEnabledSetting(ComponentName(context, icon.aliasName))
            state == PackageManager.COMPONENT_ENABLED_STATE_ENABLED ||
                (icon == KettuAppIcon.Default && state == PackageManager.COMPONENT_ENABLED_STATE_DEFAULT)
        } ?: KettuAppIcon.Default
    }

    fun apply(context: Context, target: KettuAppIcon) {
        val pm = context.packageManager
        KettuAppIcon.entries.forEach { icon ->
            val nextState = if (icon == target) {
                PackageManager.COMPONENT_ENABLED_STATE_ENABLED
            } else {
                PackageManager.COMPONENT_ENABLED_STATE_DISABLED
            }
            pm.setComponentEnabledSetting(
                ComponentName(context, icon.aliasName),
                nextState,
                PackageManager.DONT_KILL_APP,
            )
        }
        AppShortcutsController.refreshForActiveLauncherIcon(context)
    }
}

/** Visual privacy cover state matching iOS `AppLock.Cover`. */
enum class AppLockCover {
    CLEAR,
    BLURRED,
    LOCKED,
}

/**
 * 应用生物识别锁控制器，1:1 复刻 iOS AppLock.swift 规则：
 * - 打开 App 锁定、多久后锁定（立即/1分/5分/15分）、允许授权前验证、完全访问前验证
 * - 切后台/进入最近任务前 0.2s 平滑模糊遮罩，自身弹生物识别时不模糊
 * - 离开终端超过 5 分钟再回来需要重新解锁
 */
class AppLockController(context: Context) {
    private val prefs = context.getSharedPreferences("kettu_lock_prefs", Context.MODE_PRIVATE)

    private val _lockApp = MutableStateFlow(prefs.getBoolean("lockApp", false))
    val lockApp: StateFlow<Boolean> = _lockApp.asStateFlow()

    private val _lockDelaySeconds = MutableStateFlow(prefs.getInt("lockDelaySeconds", 60))
    val lockDelaySeconds: StateFlow<Int> = _lockDelaySeconds.asStateFlow()

    private val _confirmApprovals = MutableStateFlow(prefs.getBoolean("confirmApprovals", false))
    val confirmApprovals: StateFlow<Boolean> = _confirmApprovals.asStateFlow()

    private val _confirmFullAccess = MutableStateFlow(prefs.getBoolean("confirmFullAccess", false))
    val confirmFullAccess: StateFlow<Boolean> = _confirmFullAccess.asStateFlow()

    private val _locked = MutableStateFlow(_lockApp.value)
    val locked: StateFlow<Boolean> = _locked.asStateFlow()

    private val _obscured = MutableStateFlow(false)
    val obscured: StateFlow<Boolean> = _obscured.asStateFlow()

    /** Current visual cover state (`LOCKED` takes precedence over multitasking `BLURRED`). */
    val cover: AppLockCover
        get() = when {
            _locked.value -> AppLockCover.LOCKED
            _obscured.value -> AppLockCover.BLURRED
            else -> AppLockCover.CLEAR
        }

    private var leftForegroundAtMs: Long = 0L
    private var authenticatingInternal = false
    private var terminalLeftAtMs: Long = 0L
    private var terminalUnlocked = true
    private var promptActivity: WeakReference<FragmentActivity>? = null
    private val verifying = Mutex()

    fun setLockApp(on: Boolean) {
        _lockApp.value = on
        prefs.edit().putBoolean("lockApp", on).apply()
        if (!on) _locked.value = false
    }

    fun setLockDelaySeconds(seconds: Int) {
        _lockDelaySeconds.value = seconds
        prefs.edit().putInt("lockDelaySeconds", seconds).apply()
    }

    fun setConfirmApprovals(on: Boolean) {
        _confirmApprovals.value = on
        prefs.edit().putBoolean("confirmApprovals", on).apply()
    }

    fun setConfirmFullAccess(on: Boolean) {
        _confirmFullAccess.value = on
        prefs.edit().putBoolean("confirmFullAccess", on).apply()
    }

    fun onEnterBackground() {
        if (authenticatingInternal) return
        leftForegroundAtMs = System.currentTimeMillis()
        if (_lockApp.value) _obscured.value = true
    }

    fun onEnterForeground() {
        _obscured.value = false
        if (!_lockApp.value) return
        if (leftForegroundAtMs > 0L) {
            val elapsedSec = (System.currentTimeMillis() - leftForegroundAtMs) / 1000L
            if (elapsedSec >= _lockDelaySeconds.value) {
                _locked.value = true
            }
        }
    }

    fun unlock(activity: FragmentActivity, title: String, onUnlocked: () -> Unit = {}) {
        authenticatingInternal = true
        BiometricHelper.authenticate(activity, title) { ok ->
            authenticatingInternal = false
            if (ok) {
                _locked.value = false
                onUnlocked()
            }
        }
    }

    fun verifySensitiveAction(activity: FragmentActivity, title: String, onVerified: () -> Unit) {
        confirmSensitiveAction(activity = activity, title = title) { ok ->
            if (ok) onVerified()
        }
    }

    /** Prompts biometric or device credential authentication and delivers both approval and cancellation. */
    fun confirmSensitiveAction(
        activity: FragmentActivity,
        title: String,
        subtitle: String? = null,
        onResult: (Boolean) -> Unit,
    ) {
        authenticatingInternal = true
        BiometricHelper.authenticate(activity, title, subtitle) { ok ->
            authenticatingInternal = false
            onResult(ok)
        }
    }

    /** The activity Kettu's own prompts show in, kept from its start to its stop. */
    fun attach(activity: FragmentActivity) {
        promptActivity = WeakReference(activity)
    }

    fun detach(activity: FragmentActivity) {
        if (promptActivity?.get() === activity) promptActivity = null
    }

    /** Whether an answer that allows a request may go: at once, unless the user asked to verify first. */
    suspend fun mayAllow(): Boolean =
        !_confirmApprovals.value || verify(KettuStrings.t("Allow the agent's request"))

    private val fullAccessPrompt = SharedPrompt { verify(KettuStrings.t("Choose Full access")) }

    /** Whether Full access may be chosen: at once, unless the user asked to verify first. */
    suspend fun mayChooseFullAccess(): Boolean =
        !_confirmFullAccess.value || fullAccessPrompt.answer()

    private suspend fun verify(title: String): Boolean = withContext(Dispatchers.Main.immediate) {
        verifying.withLock {
            // Without Kettu on screen there is no prompt to show, so nothing that needs one goes.
            val activity = promptActivity?.get()
                ?.takeIf { it.lifecycle.currentState.isAtLeast(Lifecycle.State.STARTED) }
                ?: return@withLock false
            suspendCancellableCoroutine { cont ->
                authenticatingInternal = true
                BiometricHelper.authenticate(activity, title) { ok ->
                    authenticatingInternal = false
                    if (cont.isActive) cont.resume(ok)
                }
            }
        }
    }

    fun onLeaveTerminal() {
        terminalLeftAtMs = System.currentTimeMillis()
    }

    fun isTerminalLocked(): Boolean {
        if (!terminalUnlocked) return true
        if (terminalLeftAtMs > 0L && System.currentTimeMillis() - terminalLeftAtMs > 5 * 60_000L) {
            terminalUnlocked = false
            return true
        }
        return false
    }

    fun unlockTerminal(activity: FragmentActivity, title: String, onDone: () -> Unit) {
        verifySensitiveAction(activity, title) {
            terminalUnlocked = true
            terminalLeftAtMs = 0L
            onDone()
        }
    }
}

/** 本地诊断日志与崩溃捕获（只记录连接、错误和调用栈，严禁记录会话内容与密钥）。 */
class CrashReports(context: Context) {
    private val dir = File(context.filesDir, "diagnostics").apply { mkdirs() }
    private val crashFile = File(dir, "last_crash.txt")
    private val logFile = File(dir, "app.log")
    private val prefs = context.getSharedPreferences("kettu_crash_prefs", Context.MODE_PRIVATE)

    private val _notice = MutableStateFlow(prefs.getBoolean("pendingNotice", false))
    val notice: StateFlow<Boolean> = _notice.asStateFlow()

    fun install() {
        val prev = Thread.getDefaultUncaughtExceptionHandler()
        Thread.setDefaultUncaughtExceptionHandler { thread, throwable ->
            try {
                val ts = SimpleDateFormat("yyyy-MM-dd HH:mm:ss", Locale.US).format(Date())
                crashFile.writeText("$ts [${thread.name}]\n${throwable.stackTraceToString()}")
                prefs.edit().putBoolean("pendingNotice", true).commit()
            } catch (_: Throwable) {
            }
            prev?.uncaughtException(thread, throwable)
        }
    }

    fun log(category: String, message: String) {
        try {
            val ts = SimpleDateFormat("HH:mm:ss.SSS", Locale.US).format(Date())
            if (logFile.length() > 512 * 1024) {
                val tail = logFile.readLines().takeLast(200).joinToString("\n")
                logFile.writeText(tail + "\n")
            }
            logFile.appendText("$ts [$category] $message\n")
        } catch (_: Throwable) {
        }
    }

    fun closeNotice() {
        _notice.value = false
        prefs.edit().putBoolean("pendingNotice", false).apply()
    }

    fun hasCrashReport(): Boolean = crashFile.exists()

    fun packBundle(
        includeLog: Boolean = true,
        includeCrash: Boolean = false,
        deviceFacts: Map<String, String> = defaultDeviceFacts(),
        screenshots: List<DiagnosticScreenshot> = emptyList(),
    ): ByteArray = packDiagnosticBundle(
        deviceFacts = deviceFacts,
        logFile = logFile,
        crashFile = crashFile,
        includeLog = includeLog,
        includeCrash = includeCrash,
        screenshots = screenshots,
    )

    companion object {
        /** Builds the non-sensitive device facts written into every Android diagnostic bundle. */
        fun defaultDeviceFacts(computers: List<String> = emptyList()): Map<String, String> = buildMap {
            put("app", "${BuildConfig.VERSION_NAME} (${BuildConfig.VERSION_CODE})")
            put("system", "Android ${Build.VERSION.RELEASE} (API ${Build.VERSION.SDK_INT})")
            val model = listOfNotNull(
                Build.MANUFACTURER?.takeIf { it.isNotBlank() },
                Build.MODEL?.takeIf { it.isNotBlank() },
            ).joinToString(" ").ifBlank { "Android" }
            put("model", model)
            val versions = computers.map { it.trim() }.filter { it.isNotEmpty() }.joinToString(", ")
            if (versions.isNotEmpty()) {
                put("computers", versions)
            }
        }
    }
}

/**
 * Packs an Android diagnostic report archive in memory.
 * Always writes `device.json` so the ZIP begins with a local file header (`PK\x03\x04`)
 * and passes `/api/v1/reports` validation even when no log, crash, or screenshot exists.
 * Screenshots are written under `screenshots/screenshot-<n>.<ext>` (at most 4, each `<= 2 MB`).
 */
internal fun packDiagnosticBundle(
    deviceFacts: Map<String, String>,
    logFile: File?,
    crashFile: File?,
    includeLog: Boolean,
    includeCrash: Boolean,
    screenshots: List<DiagnosticScreenshot> = emptyList(),
): ByteArray {
    val validScreenshots = screenshots
        .filter { it.bytes.isNotEmpty() }
        .take(MAX_REPORT_SCREENSHOTS)
    for (shot in validScreenshots) {
        require(shot.bytes.size <= MAX_REPORT_SCREENSHOT_BYTES) {
            "Screenshot attachment exceeds $MAX_REPORT_SCREENSHOT_BYTES bytes (${shot.bytes.size})"
        }
    }

    val out = ByteArrayOutputStream()
    ZipOutputStream(out).use { zos ->
        val deviceJson = buildJsonObject {
            for ((key, value) in deviceFacts.entries.sortedBy { it.key }) {
                put(key, value)
            }
        }.toString()
        zos.putNextEntry(ZipEntry("device.json"))
        zos.write(deviceJson.toByteArray(Charsets.UTF_8))
        zos.closeEntry()

        if (includeLog && logFile != null && logFile.exists()) {
            zos.putNextEntry(ZipEntry("android.log"))
            zos.write(logFile.readBytes())
            zos.closeEntry()
        }
        if (includeCrash && crashFile != null && crashFile.exists()) {
            zos.putNextEntry(ZipEntry("crash.txt"))
            zos.write(crashFile.readBytes())
            zos.closeEntry()
        }
        validScreenshots.forEachIndexed { index, shot ->
            zos.putNextEntry(ZipEntry(reportScreenshotEntryPath(index, shot.fileExtension)))
            zos.write(shot.bytes)
            zos.closeEntry()
        }
    }
    return out.toByteArray()
}
