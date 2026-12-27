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

/** Control-C interrupt byte (`ETX`) sent immediately by the terminal `^C` key. */
internal const val TERMINAL_CTRL_C: String = "\u0003"

private val US_SHIFT_MAP: Map<Char, Char> = mapOf(
    '1' to '!',
    '2' to '@',
    '3' to '#',
    '4' to '$',
    '5' to '%',
    '6' to '^',
    '7' to '&',
    '8' to '*',
    '9' to '(',
    '0' to ')',
    '-' to '_',
    '=' to '+',
    '[' to '{',
    ']' to '}',
    '\\' to '|',
    ';' to ':',
    '\'' to '"',
    ',' to '<',
    '.' to '>',
    '/' to '?',
    '`' to '~',
)

private fun applyShiftToChar(ch: Char): Char = when {
    ch in 'a'..'z' -> ch.uppercaseChar()
    else -> US_SHIFT_MAP[ch] ?: ch
}

/**
 * Applies sticky Ctrl / Alt / Shift modifiers to a single terminal keystroke payload:
 * - Arrow keys (`CSI A..D`, `SS3 A..D`, Home/End `H`/`F`) encode xterm CSI modifier parameters
 *   (`CSI 1 ; <mod> <final>`, where `mod = 1 + shift(1) + alt(2) + ctrl(4)`).
 * - `Shift + Tab` (`\t`) encodes ANSI Backtab (`\u001B[Z`), prefixed with `\u001B` when `Alt` is also set.
 * - Printable characters apply `Shift` (ASCII letters & US shifted punctuation), then `Ctrl` (C0
 *   control byte), then `Alt` (`\u001B` prefix), leaving any remaining multi-char tail untouched.
 * - Existing C0 control bytes (such as `^C` `\u0003`, `\u001B`, `\r`, `\n`) are preserved intact
 *   (with `\u001B` prefix only when `Alt` is active).
 */
internal fun applyStickyModifiers(
    input: String,
    ctrl: Boolean,
    alt: Boolean,
    shift: Boolean = false,
): String {
    if (input.isEmpty() || (!ctrl && !alt && !shift)) return input

    // Arrow / Home / End sequences: CSI (`\u001B[X`) or SS3 (`\u001BOX`)
    if (input.length == 3 && input[0] == '\u001B' && (input[1] == '[' || input[1] == 'O')) {
        val finalChar = input[2]
        if (finalChar == 'A' || finalChar == 'B' || finalChar == 'C' || finalChar == 'D' ||
            finalChar == 'H' || finalChar == 'F'
        ) {
            val mod = 1 + (if (shift) 1 else 0) + (if (alt) 2 else 0) + (if (ctrl) 4 else 0)
            return "\u001B[1;${mod}$finalChar"
        }
    }

    // Tab (`\t`): Shift+Tab -> ANSI Backtab (`\u001B[Z`)
    if (input == "\t") {
        val base = if (shift && !ctrl) "\u001B[Z" else "\t"
        return if (alt) "\u001B$base" else base
    }

    // Preserve standalone ESC, CR, LF, and existing C0 control bytes (including ^C `\u0003`)
    if (input.length == 1 && input[0].code < 0x20) {
        return if (alt) "\u001B$input" else input
    }

    val rawCh = input[0]
    val rest = input.substring(1)
    val shifted = if (shift) applyShiftToChar(rawCh) else rawCh
    val base = if (ctrl) {
        val upper = shifted.uppercaseChar()
        when {
            shifted == ' ' -> "\u0000"
            shifted == '?' -> "\u007F"
            upper in '@'..'_' -> (upper.code and 0x1F).toChar().toString()
            else -> shifted.toString()
        }
    } else {
        shifted.toString()
    }
    return (if (alt) "\u001B$base" else base) + rest
}
