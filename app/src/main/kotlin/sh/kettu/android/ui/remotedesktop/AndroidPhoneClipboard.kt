package cn.sparkon.tutti.ui.remotedesktop

import android.content.ClipData
import android.content.ClipDescription
import android.content.ClipboardManager
import android.content.Context
import cn.sparkon.tutti.system.CLIPBOARD_EXTRA_IS_SENSITIVE
import sh.kettu.kit.model.RemoteDesktopPhoneClipboard

internal class AndroidPhoneClipboard(context: Context) : RemoteDesktopPhoneClipboard {
    private val manager = context.getSystemService(ClipboardManager::class.java)

    override val stamp: Long?
        get() = manager?.primaryClipDescription?.takeIf { it.hasText() }?.timestamp

    override fun read(): RemoteDesktopPhoneClipboard.Held? {
        val clip = manager?.primaryClip ?: return null
        val text = (0 until clip.itemCount).firstNotNullOfOrNull { clip.getItemAt(it).text } ?: return null
        val sensitive = clip.description.extras?.getBoolean(CLIPBOARD_EXTRA_IS_SENSITIVE) == true
        return RemoteDesktopPhoneClipboard.Held(text.toString(), sensitive)
    }

    // A text goes to the clipboard's service in one transaction, which has a limit of its own.
    override fun write(text: String): Boolean = manager != null && runCatching {
        manager.setPrimaryClip(ClipData.newPlainText(null, text))
    }.isSuccess

    private fun ClipDescription.hasText(): Boolean = hasMimeType("text/*")
}
