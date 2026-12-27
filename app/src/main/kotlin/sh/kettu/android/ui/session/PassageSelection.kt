package cn.sparkon.tutti.ui.session

import android.content.ClipboardManager
import android.view.ActionMode
import android.view.Menu
import android.view.MenuItem
import android.view.View
import androidx.compose.runtime.Composable
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberUpdatedState
import androidx.compose.ui.geometry.Rect
import androidx.compose.ui.platform.ClipEntry
import androidx.compose.ui.platform.Clipboard
import androidx.compose.ui.platform.LocalClipboard
import androidx.compose.ui.platform.LocalTextToolbar
import androidx.compose.ui.platform.LocalView
import androidx.compose.ui.platform.TextToolbar
import androidx.compose.ui.platform.TextToolbarStatus
import cn.sparkon.tutti.app.KettuStrings

/** What a reply's text selection offers beside Copy: Reply and, where there is one, Side chat, each given the selected text. */
internal class PassageActions(
    val onReply: (String) -> Unit,
    val onSideChat: ((String) -> Unit)?,
)

/**
 * Gives the text selections in [content] a menu of Copy, Reply, Side chat and Select all. A
 * selection hands out its text only by copying it, so Reply and Side chat copy into a clipboard
 * that keeps the text from the system's and passes it to the action.
 */
@Composable
internal fun PassageSelectionMenu(actions: PassageActions, content: @Composable () -> Unit) {
    val view = LocalView.current
    val system = LocalClipboard.current
    val latest by rememberUpdatedState(actions)
    val clipboard = remember(system) { PassageClipboard(system) }
    val toolbar = remember(view, clipboard) { PassageToolbar(view, clipboard) { latest } }
    DisposableEffect(toolbar) { onDispose { toolbar.hide() } }
    CompositionLocalProvider(
        LocalClipboard provides clipboard,
        LocalTextToolbar provides toolbar,
        content = content,
    )
}

private class PassageClipboard(private val system: Clipboard) : Clipboard {
    private var taking: ((String) -> Unit)? = null

    /** Runs [copy], which copies the selection, and returns the text instead of the system clipboard getting it. */
    fun take(copy: () -> Unit): String? {
        var text: String? = null
        taking = { text = it }
        try {
            // The selection copies in a coroutine started undispatched, so the text arrives before this returns.
            copy()
        } finally {
            taking = null
        }
        return text
    }

    override suspend fun getClipEntry(): ClipEntry? = system.getClipEntry()

    override suspend fun setClipEntry(clipEntry: ClipEntry?) {
        val sink = taking
        if (sink == null) {
            system.setClipEntry(clipEntry)
            return
        }
        val clip = clipEntry?.clipData
        sink(if (clip != null && clip.itemCount > 0) clip.getItemAt(0).text?.toString().orEmpty() else "")
    }

    override val nativeClipboard: ClipboardManager
        get() = system.nativeClipboard
}

private class PassageToolbar(
    private val view: View,
    private val clipboard: PassageClipboard,
    private val actions: () -> PassageActions,
) : TextToolbar {
    private var mode: ActionMode? = null
    private var rect = Rect.Zero
    private var copy: (() -> Unit)? = null
    private var selectAll: (() -> Unit)? = null

    override var status: TextToolbarStatus = TextToolbarStatus.Hidden
        private set

    override fun showMenu(
        rect: Rect,
        onCopyRequested: (() -> Unit)?,
        onPasteRequested: (() -> Unit)?,
        onCutRequested: (() -> Unit)?,
        onSelectAllRequested: (() -> Unit)?,
    ) {
        this.rect = rect
        copy = onCopyRequested
        selectAll = onSelectAllRequested
        val shown = mode
        if (shown == null) {
            status = TextToolbarStatus.Shown
            mode = view.startActionMode(callback, ActionMode.TYPE_FLOATING)
        } else {
            shown.invalidate()
        }
    }

    override fun hide() {
        status = TextToolbarStatus.Hidden
        mode?.finish()
        mode = null
    }

    /** The selected text, which leaves the selection as Copy does. */
    private fun selectedText(): String? =
        copy?.let { clipboard.take(it) }?.trim()?.takeIf { it.isNotEmpty() }

    private val callback = object : ActionMode.Callback2() {
        override fun onCreateActionMode(mode: ActionMode, menu: Menu): Boolean {
            fill(menu)
            return true
        }

        override fun onPrepareActionMode(mode: ActionMode, menu: Menu): Boolean {
            menu.clear()
            fill(menu)
            return true
        }

        override fun onActionItemClicked(mode: ActionMode, item: MenuItem): Boolean {
            when (item.itemId) {
                COPY -> copy?.invoke()
                REPLY -> selectedText()?.let(actions().onReply)
                SIDE_CHAT -> selectedText()?.let { actions().onSideChat?.invoke(it) }
                SELECT_ALL -> selectAll?.invoke()
                else -> return false
            }
            mode.finish()
            return true
        }

        override fun onDestroyActionMode(mode: ActionMode) {
            this@PassageToolbar.mode = null
            status = TextToolbarStatus.Hidden
        }

        override fun onGetContentRect(mode: ActionMode, view: View, outRect: android.graphics.Rect) {
            outRect.set(rect.left.toInt(), rect.top.toInt(), rect.right.toInt(), rect.bottom.toInt())
        }
    }

    private fun fill(menu: Menu) {
        if (copy != null) {
            menu.add(Menu.NONE, COPY, 0, KettuStrings.t("Copy")).setShowAsAction(MenuItem.SHOW_AS_ACTION_IF_ROOM)
            menu.add(Menu.NONE, REPLY, 1, KettuStrings.t("Reply")).setShowAsAction(MenuItem.SHOW_AS_ACTION_IF_ROOM)
            if (actions().onSideChat != null) {
                menu.add(Menu.NONE, SIDE_CHAT, 2, KettuStrings.t("Side chat")).setShowAsAction(MenuItem.SHOW_AS_ACTION_IF_ROOM)
            }
        }
        if (selectAll != null) {
            menu.add(Menu.NONE, SELECT_ALL, 3, KettuStrings.t("Select all")).setShowAsAction(MenuItem.SHOW_AS_ACTION_IF_ROOM)
        }
    }

    private companion object {
        const val COPY = 1
        const val REPLY = 2
        const val SIDE_CHAT = 3
        const val SELECT_ALL = 4
    }
}
