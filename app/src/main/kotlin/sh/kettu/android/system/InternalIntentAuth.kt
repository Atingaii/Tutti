package cn.sparkon.tutti.system

import android.content.Context
import android.content.Intent
import cn.sparkon.tutti.app.MainActivity
import sh.kettu.kit.push.PushNotice
import java.nio.charset.StandardCharsets
import java.security.MessageDigest
import java.security.SecureRandom
import java.util.Base64
import javax.crypto.Mac
import javax.crypto.spec.SecretKeySpec

/**
 * Pure-JVM HMAC-SHA256 signer for internal [MainActivity] intent extras.
 *
 * Binds an authentication tag to the exact set of internal action extras so extras created by
 * Kettu's own notifications and widgets verify cleanly across process restarts while untrusted
 * extras delivered to the exported activity are ignored.
 */
internal object InternalIntentSigner {
    private const val HMAC_ALGORITHM = "HmacSHA256"

    fun signFields(key: ByteArray, fields: Map<String, String>): String {
        val mac = Mac.getInstance(HMAC_ALGORITHM)
        mac.init(SecretKeySpec(key, HMAC_ALGORITHM))
        val payload = canonicalize(fields).toByteArray(StandardCharsets.UTF_8)
        return Base64.getUrlEncoder().withoutPadding().encodeToString(mac.doFinal(payload))
    }

    fun verifyFields(key: ByteArray, fields: Map<String, String>, token: String?): Boolean {
        if (token.isNullOrEmpty() || fields.isEmpty()) return false
        val expected = signFields(key, fields).toByteArray(StandardCharsets.UTF_8)
        val actual = token.toByteArray(StandardCharsets.UTF_8)
        return MessageDigest.isEqual(expected, actual)
    }

    internal fun canonicalize(fields: Map<String, String>): String = buildString {
        for (key in fields.keys.sorted()) {
            val value = fields.getValue(key)
            append(key.length)
            append(':')
            append(key)
            append('=')
            append(value.length)
            append(':')
            append(value)
            append('\n')
        }
    }
}

/**
 * Authenticates internal [MainActivity] intents issued by Kettu's notifications and Glance widgets
 * with a per-install secret kept in app-private storage (`MODE_PRIVATE`, `allowBackup="false"`).
 */
internal object InternalIntentAuth {
    private const val PREFS_NAME = "kettu_internal_intent_auth"
    private const val KEY_SECRET = "hmac_key_v1"
    private const val SECRET_BYTES = 32
    internal const val EXTRA_INTERNAL_AUTH = "cn.sparkon.tutti.internal_auth"

    private val BOOLEAN_KEYS = listOf(
        AppShortcutsController.EXTRA_OPEN_SEARCH,
        AppShortcutsController.EXTRA_OPEN_PAIRING,
        LiveUpdatesController.EXTRA_OPEN_OVERVIEW,
        AppUpdateDownloadService.EXTRA_OPEN_APP_UPDATE,
        AppUpdateDownloadService.EXTRA_AUTO_INSTALL_UPDATE,
        MainActivity.EXTRA_OPEN_NEW_SESSION,
    )

    private val STRING_KEYS = listOf(
        AppShortcutsController.EXTRA_SHORTCUT_ID,
        KettuNotificationManager.EXTRA_DISCOVERY_HOST_ID,
        PushNotice.USER_INFO_KEY,
        MainActivity.EXTRA_OPEN_USAGE_HOST_ID,
        MainActivity.EXTRA_OPEN_ROUTINES_HOST_ID,
        KettuNotificationManager.EXTRA_HOST_ID,
        MainActivity.EXTRA_TASK_ID,
        KettuNotificationManager.EXTRA_SESSION_ID,
        KettuNotificationManager.EXTRA_TYPED_ANSWER,
        KettuNotificationManager.EXTRA_REQUEST_ID,
    )

    private val INT_KEYS = listOf(
        KettuNotificationManager.EXTRA_DISCOVERY_REQUEST_ID,
    )

    private val lock = Any()

    @Volatile
    private var cachedKey: ByteArray? = null

    /** Attaches an HMAC tag covering all internal action extras currently on [intent]. */
    fun sign(context: Context, intent: Intent): Intent {
        val fields = extractInternalFields(intent)
        if (fields.isEmpty()) return intent
        val token = InternalIntentSigner.signFields(secretKey(context), fields)
        intent.putExtra(EXTRA_INTERNAL_AUTH, token)
        return intent
    }

    /** Returns true only when [intent] carries a valid HMAC matching its internal action extras. */
    fun verify(context: Context, intent: Intent): Boolean {
        val token = intent.getStringExtra(EXTRA_INTERNAL_AUTH) ?: return false
        val fields = extractInternalFields(intent)
        return InternalIntentSigner.verifyFields(secretKey(context), fields, token)
    }

    private fun extractInternalFields(intent: Intent): Map<String, String> {
        val out = LinkedHashMap<String, String>()
        for (key in BOOLEAN_KEYS) {
            if (intent.hasExtra(key)) {
                out[key] = "B:${intent.getBooleanExtra(key, false)}"
            }
        }
        for (key in STRING_KEYS) {
            if (intent.hasExtra(key)) {
                out[key] = "S:${intent.getStringExtra(key).orEmpty()}"
            }
        }
        for (key in INT_KEYS) {
            if (intent.hasExtra(key)) {
                out[key] = "I:${intent.getIntExtra(key, 0)}"
            }
        }
        return out
    }

    private fun secretKey(context: Context): ByteArray {
        cachedKey?.let { return it }
        synchronized(lock) {
            cachedKey?.let { return it }
            val prefs = context.applicationContext.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
            val existing = prefs.getString(KEY_SECRET, null)
                ?.let { raw -> runCatching { Base64.getDecoder().decode(raw) }.getOrNull() }
                ?.takeIf { it.size == SECRET_BYTES }
            if (existing != null) {
                cachedKey = existing
                return existing
            }
            val fresh = ByteArray(SECRET_BYTES).also { SecureRandom().nextBytes(it) }
            prefs.edit().putString(KEY_SECRET, Base64.getEncoder().encodeToString(fresh)).apply()
            cachedKey = fresh
            return fresh
        }
    }
}
