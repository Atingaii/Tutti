package cn.sparkon.tutti.system

import android.app.Activity
import android.app.ActivityOptions
import android.app.KeyguardManager
import android.app.PendingIntent
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.provider.Settings
import android.security.keystore.KeyGenParameterSpec
import android.security.keystore.KeyProperties
import android.util.Base64
import android.window.SplashScreen
import androidx.annotation.StyleRes
import androidx.biometric.BiometricManager
import androidx.biometric.BiometricPrompt
import androidx.core.content.ContextCompat
import androidx.fragment.app.FragmentActivity
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.LifecycleEventObserver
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
import cn.sparkon.tutti.R
import cn.sparkon.tutti.app.KettuApplication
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
                throw IllegalStateException("AndroidKeyStore alias $alias exists but returned null key") // not a count: a name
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

/** Device authentication readiness for app lock and sensitive-action verification. */
enum class BiometricAvailability {
    READY_BIOMETRIC_OR_CREDENTIAL,
    READY_DEVICE_CREDENTIAL_ONLY,
    NOT_ENROLLED,
    UNAVAILABLE,
}

/** Result of a device owner authentication request, distinguishing cancellation from unavailable/failed checks. */
sealed interface BiometricAuthOutcome {
    data object Confirmed : BiometricAuthOutcome
    data object Cancelled : BiometricAuthOutcome
    data class Unavailable(val needsDeviceSetup: Boolean) : BiometricAuthOutcome
    data class Failed(val errorCode: Int, val message: String) : BiometricAuthOutcome
}

/** User-visible explanation when device authentication cannot complete. */
data class AppLockFailure(
    val message: String,
    val needsDeviceSetup: Boolean = false,
)

/** Classifies [BiometricManager.canAuthenticate] statuses and keyguard state into an actionable availability state. */
internal fun classifyBiometricAvailability(
    combinedStatus: Int,
    credentialStatus: Int,
    isDeviceSecure: Boolean,
): BiometricAvailability = when {
    combinedStatus == BiometricManager.BIOMETRIC_SUCCESS ->
        BiometricAvailability.READY_BIOMETRIC_OR_CREDENTIAL
    credentialStatus == BiometricManager.BIOMETRIC_SUCCESS ->
        BiometricAvailability.READY_DEVICE_CREDENTIAL_ONLY
    !isDeviceSecure ||
        combinedStatus == BiometricManager.BIOMETRIC_ERROR_NONE_ENROLLED ||
        credentialStatus == BiometricManager.BIOMETRIC_ERROR_NONE_ENROLLED ->
        BiometricAvailability.NOT_ENROLLED
    else ->
        BiometricAvailability.UNAVAILABLE
}

/** Maps a [BiometricPrompt] error callback into a typed [BiometricAuthOutcome]. */
internal fun classifyBiometricError(errorCode: Int, message: String): BiometricAuthOutcome = when (errorCode) {
    BiometricPrompt.ERROR_USER_CANCELED,
    BiometricPrompt.ERROR_NEGATIVE_BUTTON,
    BiometricPrompt.ERROR_CANCELED,
    -> BiometricAuthOutcome.Cancelled
    BiometricPrompt.ERROR_NO_BIOMETRICS,
    BiometricPrompt.ERROR_NO_DEVICE_CREDENTIAL,
    BiometricPrompt.ERROR_HW_NOT_PRESENT,
    -> BiometricAuthOutcome.Unavailable(needsDeviceSetup = true)
    else -> BiometricAuthOutcome.Failed(errorCode = errorCode, message = message.trim())
}

/**
 * Shared rule across notifications, Live Updates, widgets, and broadcast receivers:
 * allowing a request from outside Kettu is disabled whenever app lock or approval verification is enabled.
 */
internal fun requiresUnlockToAllowExternally(lockApp: Boolean, confirmApprovals: Boolean): Boolean =
    lockApp || confirmApprovals

/** Formats a user-facing notice for a non-confirmed authentication outcome on the app lock cover. */
internal fun failureForUnlockOutcome(outcome: BiometricAuthOutcome): AppLockFailure? = when (outcome) {
    BiometricAuthOutcome.Confirmed,
    BiometricAuthOutcome.Cancelled,
    -> null
    is BiometricAuthOutcome.Unavailable -> if (outcome.needsDeviceSetup) {
        AppLockFailure(
            message = KettuStrings.t(
                "Screen lock or biometrics are turned off. Set up a screen lock in Android settings to unlock Kettu.",
            ),
            needsDeviceSetup = true,
        )
    } else {
        AppLockFailure(
            message = KettuStrings.t("Device verification is unavailable right now. Try again in a moment."),
            needsDeviceSetup = false,
        )
    }
    is BiometricAuthOutcome.Failed -> AppLockFailure(
        message = outcome.message.ifBlank { KettuStrings.t("Verification failed. Try again.") },
        needsDeviceSetup = false,
    )
}

/** Formats a user-facing notice for a non-confirmed sensitive-action authentication outcome. */
internal fun failureForAuthOutcome(outcome: BiometricAuthOutcome): AppLockFailure? = when (outcome) {
    BiometricAuthOutcome.Confirmed,
    BiometricAuthOutcome.Cancelled,
    -> null
    is BiometricAuthOutcome.Unavailable -> if (outcome.needsDeviceSetup) {
        AppLockFailure(
            message = KettuStrings.t("Set up biometrics or a screen lock in Android settings first"),
            needsDeviceSetup = true,
        )
    } else {
        AppLockFailure(
            message = KettuStrings.t("Device verification is unavailable right now. Try again in a moment."),
            needsDeviceSetup = false,
        )
    }
    is BiometricAuthOutcome.Failed -> AppLockFailure(
        message = outcome.message.ifBlank { KettuStrings.t("Verification failed. Try again.") },
        needsDeviceSetup = false,
    )
}

/** Opens Android's security settings screen (falling back to top-level Settings) so the user can configure a screen lock. */
internal fun openDeviceSecuritySettings(context: Context): Boolean {
    val flags = if (context is Activity) 0 else Intent.FLAG_ACTIVITY_NEW_TASK
    val securityIntent = Intent(Settings.ACTION_SECURITY_SETTINGS).addFlags(flags)
    if (runCatching { context.startActivity(securityIntent) }.isSuccess) return true
    val fallbackIntent = Intent(Settings.ACTION_SETTINGS).addFlags(flags)
    return runCatching { context.startActivity(fallbackIntent) }.isSuccess
}

/** 生物识别与锁屏凭据辅助封装（支持指纹、人脸与设备锁屏密码回退）。 */
object BiometricHelper {
    private const val ALLOWED =
        BiometricManager.Authenticators.BIOMETRIC_STRONG or
            BiometricManager.Authenticators.BIOMETRIC_WEAK or
            BiometricManager.Authenticators.DEVICE_CREDENTIAL

    private const val CREDENTIAL_ONLY = BiometricManager.Authenticators.DEVICE_CREDENTIAL

    fun availability(context: Context): BiometricAvailability {
        val mgr = BiometricManager.from(context)
        val combined = mgr.canAuthenticate(ALLOWED)
        val credential = mgr.canAuthenticate(CREDENTIAL_ONLY)
        val keyguardSecure = context.getSystemService(KeyguardManager::class.java)?.isDeviceSecure == true
        return classifyBiometricAvailability(
            combinedStatus = combined,
            credentialStatus = credential,
            isDeviceSecure = keyguardSecure,
        )
    }

    fun isAvailable(context: Context): Boolean = when (availability(context)) {
        BiometricAvailability.READY_BIOMETRIC_OR_CREDENTIAL,
        BiometricAvailability.READY_DEVICE_CREDENTIAL_ONLY,
        -> true
        BiometricAvailability.NOT_ENROLLED,
        BiometricAvailability.UNAVAILABLE,
        -> false
    }

    /**
     * Prompts biometric or device-credential verification and reports a typed [BiometricAuthOutcome].
     * Never confirms automatically when no screen lock or authenticator is available.
     */
    fun authenticateOutcome(
        activity: FragmentActivity,
        title: String,
        subtitle: String? = null,
        onResult: (BiometricAuthOutcome) -> Unit,
    ) {
        val allowedAuthenticators = when (availability(activity)) {
            BiometricAvailability.READY_BIOMETRIC_OR_CREDENTIAL -> ALLOWED
            BiometricAvailability.READY_DEVICE_CREDENTIAL_ONLY -> CREDENTIAL_ONLY
            BiometricAvailability.NOT_ENROLLED -> {
                onResult(BiometricAuthOutcome.Unavailable(needsDeviceSetup = true))
                return
            }
            BiometricAvailability.UNAVAILABLE -> {
                onResult(BiometricAuthOutcome.Unavailable(needsDeviceSetup = false))
                return
            }
        }
        var settled = false
        fun finish(outcome: BiometricAuthOutcome) {
            if (settled) return
            settled = true
            onResult(outcome)
        }
        val executor = ContextCompat.getMainExecutor(activity)
        val prompt = BiometricPrompt(
            activity,
            executor,
            object : BiometricPrompt.AuthenticationCallback() {
                override fun onAuthenticationSucceeded(result: BiometricPrompt.AuthenticationResult) {
                    finish(BiometricAuthOutcome.Confirmed)
                }

                override fun onAuthenticationError(errorCode: Int, errString: CharSequence) {
                    finish(classifyBiometricError(errorCode, errString.toString()))
                }

                override fun onAuthenticationFailed() {
                    // Single recognition mismatch lets the system prompt keep retrying.
                }
            },
        )
        val info = BiometricPrompt.PromptInfo.Builder()
            .setTitle(title)
            .apply { if (!subtitle.isNullOrBlank()) setSubtitle(subtitle) }
            .setAllowedAuthenticators(allowedAuthenticators)
            .build()
        runCatching { prompt.authenticate(info) }.onFailure { err ->
            finish(BiometricAuthOutcome.Failed(BiometricPrompt.ERROR_VENDOR, err.message.orEmpty()))
        }
    }

    fun authenticate(
        activity: FragmentActivity,
        title: String,
        subtitle: String? = null,
        onResult: (Boolean) -> Unit,
    ) {
        authenticateOutcome(activity, title, subtitle) { outcome ->
            onResult(outcome is BiometricAuthOutcome.Confirmed)
        }
    }
}

/** Selectable launcher app icon variants across the Classic, Origami and Curled Fox sets. */
enum class KettuAppIcon(
    val key: String,
    val label: String,
    val aliasName: String,
    val isOrigami: Boolean = false,
    val isCurled: Boolean = false,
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
    OrigamiRose("origami-rose", "Origami Rose", "cn.sparkon.tutti.launcher.OrigamiRoseIcon", true),
    CurledWarm("curled-warm", "Curled Warm", "cn.sparkon.tutti.launcher.CurledWarmIcon", isCurled = true),
    CurledNight("curled-night", "Curled Night", "cn.sparkon.tutti.launcher.CurledNightIcon", isCurled = true),
    CurledSnow("curled-snow", "Curled Snow", "cn.sparkon.tutti.launcher.CurledSnowIcon", isCurled = true),
    CurledInk("curled-ink", "Curled Ink", "cn.sparkon.tutti.launcher.CurledInkIcon", isCurled = true);

    companion object {
        val classicEntries: List<KettuAppIcon> = entries.filterNot { it.isOrigami || it.isCurled }
        val origamiEntries: List<KettuAppIcon> = entries.filter { it.isOrigami }
        val curledEntries: List<KettuAppIcon> = entries.filter { it.isCurled }

        fun fromKey(key: String?): KettuAppIcon = entries.firstOrNull { it.key == key } ?: Default
    }
}

/** The app's entries in the launcher, one for each icon, and the icon that was chosen last. */
internal interface LauncherEntries {
    var chosen: KettuAppIcon?
    fun isOn(icon: KettuAppIcon): Boolean
    fun turn(icon: KettuAppIcon, on: Boolean)
}

/** The icon in use: the chosen one, and for an install from before the choice was kept, the entry that is on. */
internal fun LauncherEntries.current(): KettuAppIcon =
    chosen?.takeIf(::isOn) ?: KettuAppIcon.entries.firstOrNull(::isOn) ?: KettuAppIcon.Default

/** Shows [icon] in the launcher. The entry before it stays on until [turnOffOthers]. */
internal fun LauncherEntries.choose(icon: KettuAppIcon) {
    chosen = icon
    if (!isOn(icon)) turn(icon, true)
}

/**
 * Leaves the icon in use as the only entry; when none is on, turns it on. [except] stays: the entry
 * the app on screen was started from, as the system closes the app that goes with an entry turned
 * off. True when no other entry is left on.
 */
internal fun LauncherEntries.turnOffOthers(except: KettuAppIcon? = null): Boolean {
    val current = current()
    if (!isOn(current)) turn(current, true)
    val others = KettuAppIcon.entries.filter { it != current && isOn(it) }
    others.filter { it != except }.forEach { turn(it, false) }
    return except == null || except !in others
}

private class PackageLauncherEntries(private val context: Context) : LauncherEntries {
    private val prefs = context.getSharedPreferences("kettu_app_icon_prefs", Context.MODE_PRIVATE)

    override var chosen: KettuAppIcon?
        get() = prefs.getString(KEY_CHOSEN, null)?.let { key -> KettuAppIcon.entries.firstOrNull { it.key == key } }
        set(value) {
            prefs.edit().putString(KEY_CHOSEN, value?.key).commit()
        }

    override fun isOn(icon: KettuAppIcon): Boolean {
        val state = context.packageManager.getComponentEnabledSetting(ComponentName(context, icon.aliasName))
        return state == PackageManager.COMPONENT_ENABLED_STATE_ENABLED ||
            (icon == KettuAppIcon.Default && state == PackageManager.COMPONENT_ENABLED_STATE_DEFAULT)
    }

    override fun turn(icon: KettuAppIcon, on: Boolean) {
        context.packageManager.setComponentEnabledSetting(
            ComponentName(context, icon.aliasName),
            if (on) PackageManager.COMPONENT_ENABLED_STATE_ENABLED else PackageManager.COMPONENT_ENABLED_STATE_DISABLED,
            PackageManager.DONT_KILL_APP,
        )
    }

    private companion object {
        const val KEY_CHOSEN = "chosen"
    }
}

/**
 * Changes the launcher icon. Turning off the entry the app was started from closes the app, so the
 * old one goes once the app is no longer on screen, or at its next start.
 */
object AppIconSwitcher {
    @Volatile
    private var othersLeft = false

    fun current(context: Context): KettuAppIcon = PackageLauncherEntries(context).current()

    fun apply(context: Context, target: KettuAppIcon) {
        PackageLauncherEntries(context).choose(target)
        othersLeft = true
        AppShortcutsController.refreshForActiveLauncherIcon(context)
    }

    /** At a start, [launchedFrom] being the entry or the activity that was opened. */
    fun onStart(context: Context, launchedFrom: ComponentName?) {
        val from = KettuAppIcon.entries.firstOrNull { it.aliasName == launchedFrom?.className }
        othersLeft = !PackageLauncherEntries(context).turnOffOthers(except = from)
    }

    fun onLeftScreen(context: Context) {
        if (!othersLeft) return
        othersLeft = !PackageLauncherEntries(context).turnOffOthers()
        // The shortcuts belong to an entry, so they are published again for the one that stays.
        AppShortcutsController.refreshForActiveLauncherIcon(context)
    }
}

/** The splash theme that draws this launcher icon. */
@StyleRes
internal fun KettuAppIcon.splashThemeRes(): Int = when (this) {
    KettuAppIcon.Default -> R.style.Theme_Kettu_Splash
    KettuAppIcon.Ink -> R.style.Theme_Kettu_Splash_Ink
    KettuAppIcon.Paper -> R.style.Theme_Kettu_Splash_Paper
    KettuAppIcon.OrangeFlat -> R.style.Theme_Kettu_Splash_OrangeFlat
    KettuAppIcon.InkSheets -> R.style.Theme_Kettu_Splash_InkSheets
    KettuAppIcon.PaperSheets -> R.style.Theme_Kettu_Splash_PaperSheets
    KettuAppIcon.OrigamiKettu -> R.style.Theme_Kettu_Splash_OrigamiKettu
    KettuAppIcon.OrigamiWarm -> R.style.Theme_Kettu_Splash_OrigamiWarm
    KettuAppIcon.OrigamiOrange -> R.style.Theme_Kettu_Splash_OrigamiOrange
    KettuAppIcon.OrigamiInk -> R.style.Theme_Kettu_Splash_OrigamiInk
    KettuAppIcon.OrigamiPaper -> R.style.Theme_Kettu_Splash_OrigamiPaper
    KettuAppIcon.OrigamiNight -> R.style.Theme_Kettu_Splash_OrigamiNight
    KettuAppIcon.OrigamiSage -> R.style.Theme_Kettu_Splash_OrigamiSage
    KettuAppIcon.OrigamiIndigo -> R.style.Theme_Kettu_Splash_OrigamiIndigo
    KettuAppIcon.OrigamiRose -> R.style.Theme_Kettu_Splash_OrigamiRose
    KettuAppIcon.CurledWarm -> R.style.Theme_Kettu_Splash_CurledWarm
    KettuAppIcon.CurledNight -> R.style.Theme_Kettu_Splash_CurledNight
    KettuAppIcon.CurledSnow -> R.style.Theme_Kettu_Splash_CurledSnow
    KettuAppIcon.CurledInk -> R.style.Theme_Kettu_Splash_CurledInk
}

/**
 * Keeps the system splash screen on the chosen launcher icon.
 *
 * The system reads the splash theme from the activity an alias targets, never from the alias, so
 * the chosen theme is handed to the platform, which keeps it for every later cold start of the app:
 * from the launcher, a notification, a shortcut, a widget or a link. It is not used for a task that
 * outlived its process; `Theme.Kettu.Splash.Launch` covers that. Android 11 and earlier have no such
 * call and keep the manifest theme.
 */
object SplashThemeSync {
    private const val PREFS = "kettu_splash_prefs"
    private const val KEY_APPLIED_THEME = "appliedTheme"

    fun sync(activity: Activity, icon: KettuAppIcon) {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.S) return
        val theme = icon.splashThemeRes()
        // By name, as the platform stores it: resource ids change between builds.
        val name = activity.resources.getResourceEntryName(theme)
        val prefs = activity.getSharedPreferences(PREFS, Context.MODE_PRIVATE)
        if (prefs.getString(KEY_APPLIED_THEME, null) == name) return
        activity.splashScreen.setSplashScreenTheme(theme)
        prefs.edit().putString(KEY_APPLIED_THEME, name).apply()
    }
}

/**
 * Opens the app from a notification.
 *
 * System UI asks for a splash screen without an icon when a notification is tapped, whatever the
 * theme says. The style set here by the intent's creator takes its place, so a cold start shows the
 * chosen icon as a start from the launcher does.
 */
internal fun openAppPendingIntent(context: Context, requestCode: Int, intent: Intent): PendingIntent {
    InternalIntentAuth.sign(context, intent)
    val options = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
        ActivityOptions.makeBasic().setSplashScreenStyle(SplashScreen.SPLASH_SCREEN_STYLE_ICON).toBundle()
    } else {
        null
    }
    return PendingIntent.getActivity(
        context,
        requestCode,
        intent,
        PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
        options,
    )
}

/** Visual privacy cover state matching iOS `AppLock.Cover`. */
enum class AppLockCover {
    CLEAR,
    BLURRED,
    LOCKED,
}

/** Persistence abstraction for [AppLockController] so lock state transitions stay JVM-testable. */
internal interface AppLockPrefs {
    fun getBoolean(key: String, defaultValue: Boolean): Boolean
    fun getInt(key: String, defaultValue: Int): Int
    fun putBoolean(key: String, value: Boolean)
    fun putInt(key: String, value: Int)
}

private class SharedPrefsAppLockPrefs(context: Context) : AppLockPrefs {
    private val prefs = context.getSharedPreferences(AppLockController.PREFS_NAME, Context.MODE_PRIVATE)
    override fun getBoolean(key: String, defaultValue: Boolean): Boolean = prefs.getBoolean(key, defaultValue)
    override fun getInt(key: String, defaultValue: Int): Int = prefs.getInt(key, defaultValue)
    override fun putBoolean(key: String, value: Boolean) {
        prefs.edit().putBoolean(key, value).apply()
    }
    override fun putInt(key: String, value: Int) {
        prefs.edit().putInt(key, value).apply()
    }
}

/** Lifecycle handle for the activity currently presenting an authentication prompt. */
internal interface PromptHost {
    val activity: FragmentActivity?
    fun isAlive(): Boolean
    fun observeDestroy(onDestroy: () -> Unit): () -> Unit
}

private class ActivityPromptHost(activity: FragmentActivity) : PromptHost {
    private val ref = WeakReference(activity)

    override val activity: FragmentActivity?
        get() = ref.get()

    override fun isAlive(): Boolean {
        val act = ref.get() ?: return false
        return !act.isDestroyed && !act.isFinishing && act.lifecycle.currentState != Lifecycle.State.DESTROYED
    }

    override fun observeDestroy(onDestroy: () -> Unit): () -> Unit {
        val act = ref.get() ?: return {}
        val lifecycle = act.lifecycle
        val observer = LifecycleEventObserver { _, event ->
            if (event == Lifecycle.Event.ON_DESTROY) {
                onDestroy()
            }
        }
        lifecycle.addObserver(observer)
        return {
            if (Looper.myLooper() == Looper.getMainLooper()) {
                lifecycle.removeObserver(observer)
            } else {
                Handler(Looper.getMainLooper()).post { lifecycle.removeObserver(observer) }
            }
        }
    }
}

/**
 * 应用生物识别锁控制器，1:1 复刻 iOS AppLock.swift 规则：
 * - 打开 App 锁定、多久后锁定（立即/1分/5分/15分）、允许授权前验证、完全访问前验证
 * - 切后台/进入最近任务前 0.2s 平滑模糊遮罩，自身弹生物识别时不模糊
 * - 离开终端超过 5 分钟再回来需要重新解锁
 */
class AppLockController internal constructor(
    private val prefs: AppLockPrefs,
    private val authenticateOutcome: (
        activity: FragmentActivity?,
        title: String,
        subtitle: String?,
        onResult: (BiometricAuthOutcome) -> Unit,
    ) -> Unit = { activity, title, subtitle, onResult ->
        if (activity == null) {
            onResult(BiometricAuthOutcome.Unavailable(needsDeviceSetup = false))
        } else {
            BiometricHelper.authenticateOutcome(activity, title, subtitle, onResult)
        }
    },
    private val nowMs: () -> Long = System::currentTimeMillis,
    private val resolvePromptHost: (() -> PromptHost?)? = null,
) {
    constructor(context: Context) : this(prefs = SharedPrefsAppLockPrefs(context))

    companion object {
        internal const val PREFS_NAME = "kettu_lock_prefs"
        internal const val KEY_LOCK_APP = "lockApp"
        internal const val KEY_LOCK_DELAY_SECONDS = "lockDelaySeconds"
        internal const val KEY_CONFIRM_APPROVALS = "confirmApprovals"
        internal const val KEY_CONFIRM_FULL_ACCESS = "confirmFullAccess"

        /**
         * Reads whether external allow actions (notifications, Live Updates, widgets) must open
         * and unlock Kettu first, using the live [AppLockController] when initialized and falling
         * back to persisted preferences in background/widget contexts.
         */
        fun requiresUnlockToAllowExternally(context: Context): Boolean {
            val live = (context.applicationContext as? KettuApplication)?.appModel?.lock
            if (live != null) return live.requiresUnlockToAllowExternally
            val prefs = context.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
            return requiresUnlockToAllowExternally(
                lockApp = prefs.getBoolean(KEY_LOCK_APP, false),
                confirmApprovals = prefs.getBoolean(KEY_CONFIRM_APPROVALS, false),
            )
        }
    }

    private val _lockApp = MutableStateFlow(prefs.getBoolean(KEY_LOCK_APP, false))
    val lockApp: StateFlow<Boolean> = _lockApp.asStateFlow()

    private val _lockDelaySeconds = MutableStateFlow(prefs.getInt(KEY_LOCK_DELAY_SECONDS, 60))
    val lockDelaySeconds: StateFlow<Int> = _lockDelaySeconds.asStateFlow()

    private val _confirmApprovals = MutableStateFlow(prefs.getBoolean(KEY_CONFIRM_APPROVALS, false))
    val confirmApprovals: StateFlow<Boolean> = _confirmApprovals.asStateFlow()

    private val _confirmFullAccess = MutableStateFlow(prefs.getBoolean(KEY_CONFIRM_FULL_ACCESS, false))
    val confirmFullAccess: StateFlow<Boolean> = _confirmFullAccess.asStateFlow()

    private val _locked = MutableStateFlow(_lockApp.value)
    val locked: StateFlow<Boolean> = _locked.asStateFlow()

    private val _obscured = MutableStateFlow(false)
    val obscured: StateFlow<Boolean> = _obscured.asStateFlow()

    private val _lockFailure = MutableStateFlow<AppLockFailure?>(null)
    val lockFailure: StateFlow<AppLockFailure?> = _lockFailure.asStateFlow()

    /** Optional hook invoked when a sensitive action verification cannot proceed due to an unavailable or failed check. */
    @Volatile
    var onAuthFailure: ((AppLockFailure) -> Unit)? = null

    /** Whether allowing a request from outside the app requires opening and unlocking Kettu first. */
    val requiresUnlockToAllowExternally: Boolean
        get() = requiresUnlockToAllowExternally(_lockApp.value, _confirmApprovals.value)

    /** Current visual cover state (`LOCKED` takes precedence over multitasking `BLURRED`). */
    val cover: AppLockCover
        get() = when {
            _locked.value -> AppLockCover.LOCKED
            _obscured.value -> AppLockCover.BLURRED
            else -> AppLockCover.CLEAR
        }

    private class PendingPrompt(
        val id: Long,
        val host: PromptHost?,
        val onAbandoned: () -> Unit,
    ) {
        var removeDestroyObserver: (() -> Unit)? = null
        var armed: Boolean = false
        var settled: Boolean = false
    }

    private val promptStateLock = Any()
    private var nextPromptId: Long = 0L
    private var activePrompt: PendingPrompt? = null

    private var leftForegroundAtMs: Long? = null
    private var terminalLeftAtMs: Long = 0L
    private var terminalUnlocked = true
    private var promptActivity: WeakReference<FragmentActivity>? = null
    private val verifying = Mutex()

    private fun pruneStalePrompt() {
        val stale = synchronized(promptStateLock) {
            val current = activePrompt
            if (current != null && current.host != null && !current.host.isAlive() && !current.settled) {
                activePrompt = null
                current.settled = true
                current
            } else {
                null
            }
        } ?: return
        stale.removeDestroyObserver?.invoke()
        stale.removeDestroyObserver = null
        if (stale.armed) stale.onAbandoned()
    }

    /**
     * Registers a new prompt bound to [host] if no live prompt is already showing.
     * Returns the assigned prompt token, or null if a live prompt is already active or [host] is destroyed.
     */
    private fun beginPrompt(host: PromptHost?, onAbandoned: () -> Unit): Long? {
        pruneStalePrompt()
        if (host != null && !host.isAlive()) return null
        val prompt = synchronized(promptStateLock) {
            if (activePrompt != null) return null
            val created = PendingPrompt(id = ++nextPromptId, host = host, onAbandoned = onAbandoned)
            if (host == null) created.armed = true
            activePrompt = created
            created
        }
        if (host != null) {
            val removeObserver = host.observeDestroy { abandonPrompt(prompt.id) }
            val stillValid = synchronized(promptStateLock) {
                if (prompt.settled || !host.isAlive()) {
                    if (activePrompt?.id == prompt.id) activePrompt = null
                    prompt.settled = true
                    false
                } else {
                    prompt.removeDestroyObserver = removeObserver
                    prompt.armed = true
                    true
                }
            }
            if (!stillValid) {
                removeObserver()
                return null
            }
        }
        return prompt.id
    }

    /** Marks [promptId] finished if it is still the active prompt; returns false for stale or late callbacks. */
    private fun completePrompt(promptId: Long): Boolean {
        val finished = synchronized(promptStateLock) {
            val current = activePrompt
            if (current != null && current.id == promptId && !current.settled) {
                activePrompt = null
                current.settled = true
                current
            } else {
                null
            }
        } ?: return false
        finished.removeDestroyObserver?.invoke()
        finished.removeDestroyObserver = null
        return true
    }

    /** Clears [promptId] without invoking its abandonment callback (for coroutine cancellation or throw). */
    private fun clearPrompt(promptId: Long) {
        completePrompt(promptId)
    }

    /** Clears [promptId] when its host activity is destroyed and notifies its caller. */
    private fun abandonPrompt(promptId: Long) {
        val abandoned = synchronized(promptStateLock) {
            val current = activePrompt
            if (current != null && current.id == promptId && !current.settled) {
                activePrompt = null
                current.settled = true
                current
            } else {
                null
            }
        } ?: return
        abandoned.removeDestroyObserver?.invoke()
        abandoned.removeDestroyObserver = null
        if (abandoned.armed) abandoned.onAbandoned()
    }

    fun setLockApp(on: Boolean) {
        _lockApp.value = on
        prefs.putBoolean(KEY_LOCK_APP, on)
        if (!on) {
            _locked.value = false
            _lockFailure.value = null
        }
    }

    fun setLockDelaySeconds(seconds: Int) {
        _lockDelaySeconds.value = seconds
        prefs.putInt(KEY_LOCK_DELAY_SECONDS, seconds)
    }

    fun setConfirmApprovals(on: Boolean) {
        _confirmApprovals.value = on
        prefs.putBoolean(KEY_CONFIRM_APPROVALS, on)
    }

    fun setConfirmFullAccess(on: Boolean) {
        _confirmFullAccess.value = on
        prefs.putBoolean(KEY_CONFIRM_FULL_ACCESS, on)
    }

    fun clearLockFailure() {
        _lockFailure.value = null
    }

    fun onEnterBackground() {
        if (leftForegroundAtMs == null) leftForegroundAtMs = nowMs()
        if (!_lockApp.value) return
        pruneStalePrompt()
        val pending = synchronized(promptStateLock) { activePrompt?.id }
        // The lock screen already covers a device-credential unlock. An approval does not.
        if (_locked.value && pending != null) return
        _obscured.value = true
        if (pending != null) abandonPrompt(pending)
    }

    fun onEnterForeground() {
        val leftAt = leftForegroundAtMs
        leftForegroundAtMs = null
        if (_lockApp.value && leftAt != null) {
            val elapsed = nowMs() - leftAt
            if (elapsed < 0 || elapsed >= _lockDelaySeconds.value * 1000L) _locked.value = true
        }
        _obscured.value = false
    }

    fun unlock(activity: FragmentActivity, title: String, onUnlocked: () -> Unit = {}) {
        unlockInternal(ActivityPromptHost(activity), title, onUnlocked)
    }

    internal fun unlockInternal(host: PromptHost?, title: String, onUnlocked: () -> Unit = {}) {
        val promptId = beginPrompt(host = host, onAbandoned = {}) ?: return
        try {
            authenticateOutcome(host?.activity, title, null) { outcome ->
                if (!completePrompt(promptId)) return@authenticateOutcome
                when (outcome) {
                    BiometricAuthOutcome.Confirmed -> {
                        _lockFailure.value = null
                        if (_lockApp.value && leftForegroundAtMs != null) _obscured.value = true
                        _locked.value = false
                        onUnlocked()
                    }
                    BiometricAuthOutcome.Cancelled -> {
                        _lockFailure.value = null
                    }
                    is BiometricAuthOutcome.Unavailable,
                    is BiometricAuthOutcome.Failed,
                    -> {
                        _lockFailure.value = failureForUnlockOutcome(outcome)
                    }
                }
            }
        } catch (t: Throwable) {
            clearPrompt(promptId)
            throw t
        }
    }

    fun verifySensitiveAction(
        activity: FragmentActivity,
        title: String,
        onFailure: (AppLockFailure) -> Unit = {},
        onVerified: () -> Unit,
    ) {
        verifySensitiveActionInternal(ActivityPromptHost(activity), title, onFailure, onVerified)
    }

    internal fun verifySensitiveActionInternal(
        host: PromptHost?,
        title: String,
        onFailure: (AppLockFailure) -> Unit = {},
        onVerified: () -> Unit,
    ) {
        confirmSensitiveActionOutcomeInternal(host = host, title = title) { outcome ->
            when (outcome) {
                BiometricAuthOutcome.Confirmed -> onVerified()
                BiometricAuthOutcome.Cancelled -> Unit
                is BiometricAuthOutcome.Unavailable,
                is BiometricAuthOutcome.Failed,
                -> {
                    failureForAuthOutcome(outcome)?.let { failure ->
                        onFailure(failure)
                        onAuthFailure?.invoke(failure)
                    }
                }
            }
        }
    }

    /** Prompts biometric or device credential authentication and delivers both approval and cancellation. */
    fun confirmSensitiveAction(
        activity: FragmentActivity,
        title: String,
        subtitle: String? = null,
        onResult: (Boolean) -> Unit,
    ) {
        confirmSensitiveActionOutcomeInternal(ActivityPromptHost(activity), title, subtitle) { outcome ->
            onResult(outcome is BiometricAuthOutcome.Confirmed)
        }
    }

    /** Prompts biometric or device credential authentication and delivers the full [BiometricAuthOutcome]. */
    fun confirmSensitiveActionOutcome(
        activity: FragmentActivity,
        title: String,
        subtitle: String? = null,
        onResult: (BiometricAuthOutcome) -> Unit,
    ) {
        confirmSensitiveActionOutcomeInternal(ActivityPromptHost(activity), title, subtitle, onResult)
    }

    internal fun confirmSensitiveActionOutcomeInternal(
        host: PromptHost?,
        title: String,
        subtitle: String? = null,
        onResult: (BiometricAuthOutcome) -> Unit,
    ) {
        val promptId = beginPrompt(host = host, onAbandoned = { onResult(BiometricAuthOutcome.Cancelled) })
        if (promptId == null) {
            onResult(BiometricAuthOutcome.Cancelled)
            return
        }
        try {
            authenticateOutcome(host?.activity, title, subtitle) { outcome ->
                if (!completePrompt(promptId)) return@authenticateOutcome
                onResult(outcome)
            }
        } catch (t: Throwable) {
            clearPrompt(promptId)
            throw t
        }
    }

    /** The activity Kettu's own prompts show in, kept from its start to its stop. */
    fun attach(activity: FragmentActivity) {
        promptActivity = WeakReference(activity)
    }

    fun detach(activity: FragmentActivity) {
        if (promptActivity?.get() === activity) promptActivity = null
        pruneStalePrompt()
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
            val host = resolvePromptHost?.invoke() ?: promptActivity?.get()
                ?.takeIf { it.lifecycle.currentState.isAtLeast(Lifecycle.State.STARTED) }
                ?.let(::ActivityPromptHost)
                ?: return@withLock false
            if (!host.isAlive()) return@withLock false
            val outcome = suspendCancellableCoroutine { cont ->
                val promptId = beginPrompt(
                    host = host,
                    onAbandoned = { if (cont.isActive) cont.resume(BiometricAuthOutcome.Cancelled) },
                )
                if (promptId == null) {
                    if (cont.isActive) cont.resume(BiometricAuthOutcome.Cancelled)
                    return@suspendCancellableCoroutine
                }
                cont.invokeOnCancellation { clearPrompt(promptId) }
                try {
                    authenticateOutcome(host.activity, title, null) { res ->
                        if (!completePrompt(promptId)) return@authenticateOutcome
                        if (cont.isActive) cont.resume(res)
                    }
                } catch (t: Throwable) {
                    clearPrompt(promptId)
                    throw t
                }
            }
            when (outcome) {
                BiometricAuthOutcome.Confirmed -> true
                BiometricAuthOutcome.Cancelled -> false
                is BiometricAuthOutcome.Unavailable,
                is BiometricAuthOutcome.Failed,
                -> {
                    failureForAuthOutcome(outcome)?.let { onAuthFailure?.invoke(it) }
                    false
                }
            }
        }
    }

    fun onLeaveTerminal() {
        terminalLeftAtMs = nowMs()
    }

    fun isTerminalLocked(): Boolean {
        if (!terminalUnlocked) return true
        if (terminalLeftAtMs > 0L && nowMs() - terminalLeftAtMs > 5 * 60_000L) {
            terminalUnlocked = false
            return true
        }
        return false
    }

    fun unlockTerminal(
        activity: FragmentActivity,
        title: String,
        onFailure: (AppLockFailure) -> Unit = {},
        onDone: () -> Unit,
    ) {
        unlockTerminalInternal(ActivityPromptHost(activity), title, onFailure, onDone)
    }

    internal fun unlockTerminalInternal(
        host: PromptHost?,
        title: String,
        onFailure: (AppLockFailure) -> Unit = {},
        onDone: () -> Unit,
    ) {
        verifySensitiveActionInternal(host, title, onFailure = onFailure) {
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
            "Screenshot attachment exceeds $MAX_REPORT_SCREENSHOT_BYTES bytes (${shot.bytes.size})" // not a count: a limit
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
