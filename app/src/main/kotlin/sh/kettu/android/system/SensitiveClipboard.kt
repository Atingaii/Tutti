package cn.sparkon.tutti.system

import android.content.ClipData
import android.content.ClipDescription
import android.content.ClipboardManager
import android.content.Context
import android.os.Build
import android.os.PersistableBundle

/**
 * Extra key matching [ClipDescription.EXTRA_IS_SENSITIVE] on API 33+ and recognized by password
 * managers on earlier Android versions.
 */
internal const val CLIPBOARD_EXTRA_IS_SENSITIVE = "android.content.extra.IS_SENSITIVE"

/** Resolves the extra key used to flag sensitive clipboard items for the given Android [sdkInt]. */
internal fun sensitiveClipboardExtraKey(sdkInt: Int = Build.VERSION.SDK_INT): String =
    if (sdkInt >= Build.VERSION_CODES.TIRAMISU) {
        ClipDescription.EXTRA_IS_SENSITIVE
    } else {
        CLIPBOARD_EXTRA_IS_SENSITIVE
    }

/** Creates a plain-text [ClipData] marked sensitive so Android 13+ hides it in the clipboard preview. */
internal fun createSensitiveClipData(
    label: CharSequence,
    text: CharSequence,
    sdkInt: Int = Build.VERSION.SDK_INT,
): ClipData {
    val clip = ClipData.newPlainText(label, text)
    clip.description.extras = PersistableBundle().apply {
        putBoolean(sensitiveClipboardExtraKey(sdkInt), true)
    }
    return clip
}

/** Copies sensitive text (secrets, one-time codes, passcodes) to the system clipboard with the sensitive flag set. */
fun copySensitiveText(context: Context, label: CharSequence, text: CharSequence): Boolean {
    val cm = context.getSystemService(Context.CLIPBOARD_SERVICE) as? ClipboardManager ?: return false
    return runCatching {
        cm.setPrimaryClip(createSensitiveClipData(label, text))
    }.isSuccess
}
