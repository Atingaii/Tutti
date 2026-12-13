package cn.sparkon.tutti.ui.terminal

import androidx.compose.runtime.Composable
import cn.sparkon.tutti.app.AppModel
import cn.sparkon.tutti.app.HostModel
import cn.sparkon.tutti.app.SessionRef
import cn.sparkon.tutti.ui.live.SurfaceInitialFocus
import cn.sparkon.tutti.ui.live.SurfacesPanelScreen

/**
 * Backward-compatible entry point for `SessionPanelKind.Terminal` in `SecondaryRouteHost`.
 *
 * Delegates to the unified hi-fi `Terminals and devices` surface screen ([SurfacesPanelScreen])
 * focused on terminals, dropping legacy bottom command-bar and `A-/A+/clear` chrome.
 */
@Composable
fun TerminalPanelScreen(
    app: AppModel,
    host: HostModel,
    sessionRef: SessionRef,
    onBack: () -> Unit,
) {
    SurfacesPanelScreen(
        app = app,
        host = host,
        sessionRef = sessionRef,
        onBack = onBack,
        initialFocus = SurfaceInitialFocus.Terminal,
    )
}

/** Applies sticky Ctrl / Alt modifiers to a single terminal keystroke payload. */
internal fun applyStickyModifiers(input: String, ctrl: Boolean, alt: Boolean): String {
    if (input.isEmpty() || (!ctrl && !alt)) return input
    val ch = input[0]
    val rest = input.substring(1)
    val base = if (ctrl) {
        val upper = ch.uppercaseChar()
        when {
            ch == ' ' -> "\u0000"
            upper in '@'..'_' || upper in 'A'..'Z' -> (upper.code and 0x1F).toChar().toString()
            ch == '?' -> "\u007F"
            else -> ch.toString()
        }
    } else {
        ch.toString()
    }
    return (if (alt) "\u001B$base" else base) + rest
}
