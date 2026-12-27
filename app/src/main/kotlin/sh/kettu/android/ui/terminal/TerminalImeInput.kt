package cn.sparkon.tutti.ui.terminal

import android.annotation.SuppressLint
import android.os.SystemClock
import android.view.KeyCharacterMap
import android.view.KeyEvent as AndroidKeyEvent
import android.view.inputmethod.EditorInfo
import android.view.inputmethod.InputConnection
import android.view.inputmethod.InputConnectionWrapper
import androidx.compose.foundation.text.BasicTextField
import androidx.compose.foundation.text.KeyboardActions
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.foundation.layout.size
import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.SideEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberUpdatedState
import androidx.compose.runtime.setValue
import androidx.compose.ui.ExperimentalComposeUiApi
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.alpha
import androidx.compose.ui.focus.FocusRequester
import androidx.compose.ui.focus.focusRequester
import androidx.compose.ui.focus.onFocusChanged
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.SolidColor
import androidx.compose.ui.input.key.onPreviewKeyEvent
import androidx.compose.ui.platform.InterceptPlatformTextInput
import androidx.compose.ui.platform.PlatformTextInputInterceptor
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.text.input.ImeAction
import androidx.compose.ui.text.input.TextFieldValue
import androidx.compose.ui.unit.dp

/** Carriage return (`CR`, 0x0D) sent to the remote PTY for Enter / Submit. */
internal const val TERMINAL_ENTER: String = "\r"

/** ASCII `DEL` (0x7F) sent to the remote PTY for Backspace. */
internal const val TERMINAL_BACKSPACE: String = "\u007F"

/**
 * Normalized IME editor actions that represent Enter / submit in the hidden terminal input field.
 */
internal enum class TerminalImeAction {
    SEND,
    DONE,
    GO,
    NEXT,
    PREVIOUS,
    SEARCH,
    UNSPECIFIED,
    NONE,
    OTHER,
}

/** Input path that triggered a terminal Enter (`\r`) emission, used for cross-channel dedup. */
internal enum class TerminalEnterSource {
    IME_ACTION,
    NEWLINE_COMMIT,
    KEY_EVENT,
}

internal data class TerminalImeTextChange(
    val nextFieldValue: TextFieldValue,
    val bytesToSend: String?,
    val resetGeneration: Int,
)

internal data class TerminalImeKeyResult(
    val consumed: Boolean,
    val bytesToSend: String? = null,
)

internal data class TerminalHardwareKeyResult(
    val consumed: Boolean,
    val bytesToSend: String? = null,
    /** True when hardware modifiers or escape sequences are already encoded and sticky toolbar modifiers should not re-apply. */
    val rawImmediate: Boolean = false,
)

private const val COMBINING_ACCENT_FLAG: Int = KeyCharacterMap.COMBINING_ACCENT
private const val COMBINING_ACCENT_MASK: Int = KeyCharacterMap.COMBINING_ACCENT_MASK

/**
 * Translates physical / hardware `KeyEvent`s into terminal byte sequences while the hidden soft-IME
 * field is unfocused (e.g. after dismissing the soft keyboard via the toolbar button or Back).
 *
 * Tracks consumed `ACTION_DOWN` keycodes so paired `ACTION_UP` events are also consumed and never
 * bubble up to trigger parent clickable handlers (such as Space/Enter activating a clickable box).
 */
internal class TerminalHardwareKeyController(
    private val combineDeadChar: (accent: Int, ch: Int) -> Int = KeyCharacterMap::getDeadChar,
) {
    private val consumedDownKeys = HashSet<Int>()
    private var pendingDeadAccent: Int = 0

    fun reset() {
        consumedDownKeys.clear()
        pendingDeadAccent = 0
    }

    fun onKeyEvent(
        native: AndroidKeyEvent,
        encodeArrowKey: (Char) -> String,
    ): TerminalHardwareKeyResult = when (native.action) {
        AndroidKeyEvent.ACTION_DOWN -> {
            val meta = native.metaState
            val unmaskedMeta = meta and (AndroidKeyEvent.META_CTRL_MASK or AndroidKeyEvent.META_ALT_MASK).inv()
            onKeyDown(
                keyCode = native.keyCode,
                metaState = meta,
                unicodeChar = native.getUnicodeChar(meta),
                unmaskedUnicodeChar = native.getUnicodeChar(unmaskedMeta),
                encodeArrowKey = encodeArrowKey,
            )
        }
        AndroidKeyEvent.ACTION_UP -> {
            if (consumedDownKeys.remove(native.keyCode)) {
                TerminalHardwareKeyResult(consumed = true)
            } else {
                TerminalHardwareKeyResult(consumed = false)
            }
        }
        else -> if (isActionMultiple(native.action)) {
            onKeyMultiple(
                keyCode = native.keyCode,
                metaState = native.metaState,
                characters = keyEventCharacters(native),
                repeatCount = native.repeatCount,
            )
        } else {
            TerminalHardwareKeyResult(consumed = false)
        }
    }

    internal fun onKeyDown(
        keyCode: Int,
        metaState: Int,
        unicodeChar: Int,
        unmaskedUnicodeChar: Int = unicodeChar,
        encodeArrowKey: (Char) -> String = { dir -> "\u001B[$dir" },
    ): TerminalHardwareKeyResult {
        if (isIgnoredHardwareKey(keyCode)) {
            return TerminalHardwareKeyResult(consumed = false)
        }
        if ((metaState and AndroidKeyEvent.META_META_ON) != 0) {
            return TerminalHardwareKeyResult(consumed = false)
        }

        val ctrl = (metaState and AndroidKeyEvent.META_CTRL_ON) != 0
        val alt = (metaState and AndroidKeyEvent.META_ALT_ON) != 0
        val altLeft = (metaState and AndroidKeyEvent.META_ALT_LEFT_ON) != 0
        val shift = (metaState and AndroidKeyEvent.META_SHIFT_ON) != 0
        val hasHardwareMod = ctrl || alt || shift

        val special: Pair<String, Boolean>? = when (keyCode) {
            AndroidKeyEvent.KEYCODE_ENTER,
            AndroidKeyEvent.KEYCODE_NUMPAD_ENTER,
            -> {
                pendingDeadAccent = 0
                if (alt) "\u001B$TERMINAL_ENTER" to true else TERMINAL_ENTER to false
            }
            AndroidKeyEvent.KEYCODE_DEL -> {
                pendingDeadAccent = 0
                if (alt) "\u001B$TERMINAL_BACKSPACE" to true else TERMINAL_BACKSPACE to false
            }
            AndroidKeyEvent.KEYCODE_FORWARD_DEL -> {
                pendingDeadAccent = 0
                encodeCsiTildeKey(3, ctrl, alt, shift) to true
            }
            AndroidKeyEvent.KEYCODE_TAB -> {
                pendingDeadAccent = 0
                if (hasHardwareMod) {
                    applyStickyModifiers("\t", ctrl = ctrl, alt = alt, shift = shift) to true
                } else {
                    "\t" to false
                }
            }
            AndroidKeyEvent.KEYCODE_ESCAPE -> {
                pendingDeadAccent = 0
                if (alt) "\u001B\u001B" to true else "\u001B" to false
            }
            AndroidKeyEvent.KEYCODE_DPAD_UP -> encodeHardwareArrow('A', encodeArrowKey, ctrl, alt, shift)
            AndroidKeyEvent.KEYCODE_DPAD_DOWN -> encodeHardwareArrow('B', encodeArrowKey, ctrl, alt, shift)
            AndroidKeyEvent.KEYCODE_DPAD_RIGHT -> encodeHardwareArrow('C', encodeArrowKey, ctrl, alt, shift)
            AndroidKeyEvent.KEYCODE_DPAD_LEFT -> encodeHardwareArrow('D', encodeArrowKey, ctrl, alt, shift)
            AndroidKeyEvent.KEYCODE_MOVE_HOME -> encodeHardwareSpecialCsi('H', ctrl, alt, shift)
            AndroidKeyEvent.KEYCODE_MOVE_END -> encodeHardwareSpecialCsi('F', ctrl, alt, shift)
            AndroidKeyEvent.KEYCODE_PAGE_UP -> {
                pendingDeadAccent = 0
                encodeCsiTildeKey(5, ctrl, alt, shift) to true
            }
            AndroidKeyEvent.KEYCODE_PAGE_DOWN -> {
                pendingDeadAccent = 0
                encodeCsiTildeKey(6, ctrl, alt, shift) to true
            }
            AndroidKeyEvent.KEYCODE_INSERT -> {
                pendingDeadAccent = 0
                encodeCsiTildeKey(2, ctrl, alt, shift) to true
            }
            AndroidKeyEvent.KEYCODE_F1 -> "\u001BOP" to true
            AndroidKeyEvent.KEYCODE_F2 -> "\u001BOQ" to true
            AndroidKeyEvent.KEYCODE_F3 -> "\u001BOR" to true
            AndroidKeyEvent.KEYCODE_F4 -> "\u001BOS" to true
            AndroidKeyEvent.KEYCODE_F5 -> "\u001B[15~" to true
            AndroidKeyEvent.KEYCODE_F6 -> "\u001B[17~" to true
            AndroidKeyEvent.KEYCODE_F7 -> "\u001B[18~" to true
            AndroidKeyEvent.KEYCODE_F8 -> "\u001B[19~" to true
            AndroidKeyEvent.KEYCODE_F9 -> "\u001B[20~" to true
            AndroidKeyEvent.KEYCODE_F10 -> "\u001B[21~" to true
            AndroidKeyEvent.KEYCODE_F11 -> "\u001B[23~" to true
            AndroidKeyEvent.KEYCODE_F12 -> "\u001B[24~" to true
            else -> null
        }
        if (special != null) {
            consumedDownKeys.add(keyCode)
            return TerminalHardwareKeyResult(
                consumed = true,
                bytesToSend = special.first,
                rawImmediate = special.second,
            )
        }

        if (ctrl) {
            pendingDeadAccent = 0
            val ctrlByte = encodeHardwareCtrlChord(keyCode, unmaskedUnicodeChar, shift) ?: return TerminalHardwareKeyResult(consumed = false)
            val bytes = if (alt) "\u001B$ctrlByte" else ctrlByte
            consumedDownKeys.add(keyCode)
            return TerminalHardwareKeyResult(consumed = true, bytesToSend = bytes, rawImmediate = true)
        }

        if (alt) {
            pendingDeadAccent = 0
            // Right-Alt (AltGr) on international layouts can produce a distinct localized character.
            if (!altLeft && unicodeChar > 0 && (unicodeChar and COMBINING_ACCENT_FLAG) == 0 && unicodeChar != unmaskedUnicodeChar) {
                consumedDownKeys.add(keyCode)
                return TerminalHardwareKeyResult(
                    consumed = true,
                    bytesToSend = String(Character.toChars(unicodeChar)),
                    rawImmediate = true,
                )
            }
            if (unmaskedUnicodeChar > 0 && (unmaskedUnicodeChar and COMBINING_ACCENT_FLAG) == 0) {
                consumedDownKeys.add(keyCode)
                return TerminalHardwareKeyResult(
                    consumed = true,
                    bytesToSend = "\u001B" + String(Character.toChars(unmaskedUnicodeChar)),
                    rawImmediate = true,
                )
            }
            return TerminalHardwareKeyResult(consumed = false)
        }

        if (unicodeChar == 0) {
            return TerminalHardwareKeyResult(consumed = false)
        }
        if ((unicodeChar and COMBINING_ACCENT_FLAG) != 0) {
            pendingDeadAccent = unicodeChar and COMBINING_ACCENT_MASK
            consumedDownKeys.add(keyCode)
            return TerminalHardwareKeyResult(consumed = true, bytesToSend = null)
        }

        val resolvedCodePoint = if (pendingDeadAccent != 0) {
            val combined = combineDeadChar(pendingDeadAccent, unicodeChar)
            pendingDeadAccent = 0
            if (combined != 0) combined else unicodeChar
        } else {
            unicodeChar
        }
        if (resolvedCodePoint <= 0) {
            return TerminalHardwareKeyResult(consumed = false)
        }
        consumedDownKeys.add(keyCode)
        return TerminalHardwareKeyResult(
            consumed = true,
            bytesToSend = String(Character.toChars(resolvedCodePoint)),
            rawImmediate = false,
        )
    }

    internal fun onKeyUp(keyCode: Int): Boolean = consumedDownKeys.remove(keyCode)

    internal fun onKeyMultiple(
        keyCode: Int,
        metaState: Int,
        characters: String?,
        repeatCount: Int = 0,
    ): TerminalHardwareKeyResult {
        if ((metaState and AndroidKeyEvent.META_META_ON) != 0) {
            return TerminalHardwareKeyResult(consumed = false)
        }
        if (keyCode == AndroidKeyEvent.KEYCODE_ENTER || keyCode == AndroidKeyEvent.KEYCODE_NUMPAD_ENTER) {
            pendingDeadAccent = 0
            val count = repeatCount.coerceAtLeast(1)
            return TerminalHardwareKeyResult(consumed = true, bytesToSend = TERMINAL_ENTER.repeat(count))
        }
        if (!characters.isNullOrEmpty()) {
            pendingDeadAccent = 0
            return TerminalHardwareKeyResult(
                consumed = true,
                bytesToSend = normalizeTerminalNewlines(characters),
            )
        }
        return TerminalHardwareKeyResult(consumed = false)
    }

    private fun encodeHardwareArrow(
        dir: Char,
        encodeArrowKey: (Char) -> String,
        ctrl: Boolean,
        alt: Boolean,
        shift: Boolean,
    ): Pair<String, Boolean> {
        pendingDeadAccent = 0
        val base = encodeArrowKey(dir)
        return if (ctrl || alt || shift) {
            applyStickyModifiers(base, ctrl = ctrl, alt = alt, shift = shift) to true
        } else {
            base to false
        }
    }

    private fun encodeHardwareSpecialCsi(
        finalChar: Char,
        ctrl: Boolean,
        alt: Boolean,
        shift: Boolean,
    ): Pair<String, Boolean> {
        pendingDeadAccent = 0
        val base = "\u001B[$finalChar"
        return if (ctrl || alt || shift) {
            applyStickyModifiers(base, ctrl = ctrl, alt = alt, shift = shift) to true
        } else {
            base to false
        }
    }

    private fun encodeCsiTildeKey(code: Int, ctrl: Boolean, alt: Boolean, shift: Boolean): String {
        if (!ctrl && !alt && !shift) return "\u001B[${code}~"
        val mod = 1 + (if (shift) 1 else 0) + (if (alt) 2 else 0) + (if (ctrl) 4 else 0)
        return "\u001B[$code;${mod}~"
    }

    private fun encodeHardwareCtrlChord(keyCode: Int, unmaskedUnicode: Int, shift: Boolean): String? {
        if (unmaskedUnicode > 0 && (unmaskedUnicode and COMBINING_ACCENT_FLAG) == 0 && unmaskedUnicode <= 0x7F) {
            val ch = unmaskedUnicode.toChar()
            val upper = ch.uppercaseChar()
            when {
                ch == ' ' || ch == '@' -> return "\u0000"
                ch == '?' -> return "\u007F"
                ch == '/' || ch == '_' -> return "\u001F"
                upper in '@'..'_' -> return (upper.code and 0x1F).toChar().toString()
            }
        }
        return when (keyCode) {
            AndroidKeyEvent.KEYCODE_SPACE -> "\u0000"
            AndroidKeyEvent.KEYCODE_2 -> if (!shift) "\u0000" else "\u0000"
            AndroidKeyEvent.KEYCODE_6 -> "\u001E"
            AndroidKeyEvent.KEYCODE_MINUS, AndroidKeyEvent.KEYCODE_SLASH -> "\u001F"
            AndroidKeyEvent.KEYCODE_LEFT_BRACKET -> "\u001B"
            AndroidKeyEvent.KEYCODE_BACKSLASH -> "\u001C"
            AndroidKeyEvent.KEYCODE_RIGHT_BRACKET -> "\u001D"
            else -> null
        }
    }

    // Explicitly pass Back and system/navigation keys through untouched instead of intercepting them.
    @SuppressLint("GestureBackNavigation")
    private fun isIgnoredHardwareKey(keyCode: Int): Boolean = when (keyCode) {
        AndroidKeyEvent.KEYCODE_SHIFT_LEFT,
        AndroidKeyEvent.KEYCODE_SHIFT_RIGHT,
        AndroidKeyEvent.KEYCODE_CTRL_LEFT,
        AndroidKeyEvent.KEYCODE_CTRL_RIGHT,
        AndroidKeyEvent.KEYCODE_ALT_LEFT,
        AndroidKeyEvent.KEYCODE_ALT_RIGHT,
        AndroidKeyEvent.KEYCODE_META_LEFT,
        AndroidKeyEvent.KEYCODE_META_RIGHT,
        AndroidKeyEvent.KEYCODE_CAPS_LOCK,
        AndroidKeyEvent.KEYCODE_NUM_LOCK,
        AndroidKeyEvent.KEYCODE_SCROLL_LOCK,
        AndroidKeyEvent.KEYCODE_FUNCTION,
        AndroidKeyEvent.KEYCODE_SYM,
        AndroidKeyEvent.KEYCODE_BACK,
        AndroidKeyEvent.KEYCODE_HOME,
        AndroidKeyEvent.KEYCODE_APP_SWITCH,
        AndroidKeyEvent.KEYCODE_MENU,
        AndroidKeyEvent.KEYCODE_VOLUME_UP,
        AndroidKeyEvent.KEYCODE_VOLUME_DOWN,
        AndroidKeyEvent.KEYCODE_VOLUME_MUTE,
        AndroidKeyEvent.KEYCODE_POWER,
        AndroidKeyEvent.KEYCODE_SLEEP,
        AndroidKeyEvent.KEYCODE_WAKEUP,
        AndroidKeyEvent.KEYCODE_CAMERA,
        AndroidKeyEvent.KEYCODE_ASSIST,
        AndroidKeyEvent.KEYCODE_VOICE_ASSIST,
        AndroidKeyEvent.KEYCODE_NOTIFICATION,
        AndroidKeyEvent.KEYCODE_HEADSETHOOK,
        AndroidKeyEvent.KEYCODE_CALL,
        AndroidKeyEvent.KEYCODE_ENDCALL,
        AndroidKeyEvent.KEYCODE_BRIGHTNESS_DOWN,
        AndroidKeyEvent.KEYCODE_BRIGHTNESS_UP,
        AndroidKeyEvent.KEYCODE_MEDIA_PLAY,
        AndroidKeyEvent.KEYCODE_MEDIA_PAUSE,
        AndroidKeyEvent.KEYCODE_MEDIA_PLAY_PAUSE,
        AndroidKeyEvent.KEYCODE_MEDIA_STOP,
        AndroidKeyEvent.KEYCODE_MEDIA_NEXT,
        AndroidKeyEvent.KEYCODE_MEDIA_PREVIOUS,
        -> true
        else -> false
    }
}

/**
 * Normalizes line breaks committed by Android IMEs (`\r\n`, `\n`, Unicode line/paragraph
 * separators) into terminal carriage return (`\r`) bytes without double-sending CRLF pairs.
 */
internal fun normalizeTerminalNewlines(text: String): String {
    if (text.isEmpty()) return text
    var needsNormalization = false
    for (ch in text) {
        if (ch == '\n' || ch == '\u0085' || ch == '\u2028' || ch == '\u2029') {
            needsNormalization = true
            break
        }
    }
    if (!needsNormalization) return text

    val out = StringBuilder(text.length)
    var i = 0
    while (i < text.length) {
        when (val ch = text[i]) {
            '\r' -> {
                out.append('\r')
                if (i + 1 < text.length && text[i + 1] == '\n') {
                    i += 2
                    continue
                }
            }
            '\n', '\u0085', '\u2028', '\u2029' -> out.append('\r')
            else -> out.append(ch)
        }
        i++
    }
    return out.toString()
}

private fun containsLineBreak(text: String): Boolean {
    for (ch in text) {
        if (ch == '\r' || ch == '\n' || ch == '\u0085' || ch == '\u2028' || ch == '\u2029') {
            return true
        }
    }
    return false
}

/** Returns true when [value] currently holds an active non-empty IME composition range. */
internal fun hasActiveImeComposition(value: TextFieldValue): Boolean {
    val comp = value.composition ?: return false
    return !comp.collapsed && value.text.isNotEmpty()
}

/**
 * Classifies an Android [EditorInfo] `IME_ACTION_*` code (including unmasked flags) into a
 * [TerminalImeAction].
 */
internal fun classifyEditorAction(editorAction: Int): TerminalImeAction =
    when (editorAction and EditorInfo.IME_MASK_ACTION) {
        EditorInfo.IME_ACTION_SEND -> TerminalImeAction.SEND
        EditorInfo.IME_ACTION_DONE -> TerminalImeAction.DONE
        EditorInfo.IME_ACTION_GO -> TerminalImeAction.GO
        EditorInfo.IME_ACTION_NEXT -> TerminalImeAction.NEXT
        EditorInfo.IME_ACTION_PREVIOUS -> TerminalImeAction.PREVIOUS
        EditorInfo.IME_ACTION_SEARCH -> TerminalImeAction.SEARCH
        EditorInfo.IME_ACTION_NONE -> TerminalImeAction.NONE
        EditorInfo.IME_ACTION_UNSPECIFIED -> TerminalImeAction.UNSPECIFIED
        else -> TerminalImeAction.OTHER
    }

/**
 * Returns true if Compose's `RecordingInputConnection` + `KeyboardActionRunner` will forward
 * [editorAction] to a `KeyboardActions` callback; false for `IME_ACTION_UNSPECIFIED`,
 * `IME_ACTION_NONE`, or unmasked/vendor codes that Compose maps to `ImeAction.Default` and drops.
 */
internal fun isHandledByComposeKeyboardActions(editorAction: Int): Boolean = when (editorAction) {
    EditorInfo.IME_ACTION_SEND,
    EditorInfo.IME_ACTION_DONE,
    EditorInfo.IME_ACTION_GO,
    EditorInfo.IME_ACTION_NEXT,
    EditorInfo.IME_ACTION_PREVIOUS,
    EditorInfo.IME_ACTION_SEARCH,
    -> true
    else -> false
}

/**
 * Stateful, pure-Kotlin coordinator for the hidden terminal IME input field.
 *
 * Responsibilities:
 * - Preserves active IME composition (`TextFieldValue.composition`, e.g. Chinese Pinyin) so
 *   uncommitted pre-edit text is not leaked to the remote PTY and confirming a candidate does not
 *   mistakenly trigger Enter (`\r`).
 * - Normalizes committed newlines (`\n`, `\r`, `\r\n`) to terminal `\r` and tracks same-frame
 *   flushed prefixes before Compose resets the underlying `EditProcessor` back to empty.
 * - Accepts diverse IME Enter signals (`Send`/`Done`/`Go`/`Next`/`Previous`/`Search`, fallback
 *   `IME_ACTION_UNSPECIFIED`/`NONE`, newline commits, `KEYCODE_ENTER`, `KEYCODE_NUMPAD_ENTER`,
 *   and `ACTION_MULTIPLE`) while deduplicating cross-channel duplicate emissions from a single tap.
 */
internal class TerminalImeInputController(
    private val nowMs: () -> Long = { SystemClock.uptimeMillis() },
    private val crossChannelDedupWindowMs: Long = DEFAULT_CROSS_CHANNEL_DEDUP_WINDOW_MS,
) {
    private var currentFieldValue: TextFieldValue = EMPTY_VALUE
    private var pendingFlushedPrefix: String = ""
    private var resetGeneration: Int = 0

    private var lastEnterSource: TerminalEnterSource? = null
    private var lastEnterAction: TerminalImeAction? = null
    private var lastEnterTimestampMs: Long = Long.MIN_VALUE
    private var lastEnterEndedWithRawCr: Boolean = false
    private var consumeNextEnterKeyUp: Boolean = false

    val currentResetGeneration: Int
        get() = resetGeneration

    val hasActiveComposition: Boolean
        get() = hasActiveImeComposition(currentFieldValue)

    val hasPendingText: Boolean
        get() = currentFieldValue.text.isNotEmpty()

    fun onTextFieldValueChange(
        next: TextFieldValue,
        hasStickyModifier: Boolean = false,
    ): TerminalImeTextChange {
        if (next.text.isEmpty()) {
            currentFieldValue = EMPTY_VALUE
            pendingFlushedPrefix = ""
            return TerminalImeTextChange(
                nextFieldValue = EMPTY_VALUE,
                bytesToSend = null,
                resetGeneration = resetGeneration,
            )
        }

        if (!hasStickyModifier && hasActiveImeComposition(next)) {
            if (pendingFlushedPrefix.isNotEmpty() && !next.text.startsWith(pendingFlushedPrefix)) {
                pendingFlushedPrefix = ""
            }
            currentFieldValue = next
            return TerminalImeTextChange(
                nextFieldValue = next,
                bytesToSend = null,
                resetGeneration = resetGeneration,
            )
        }

        val rawDelta = if (pendingFlushedPrefix.isNotEmpty() && next.text.startsWith(pendingFlushedPrefix)) {
            next.text.substring(pendingFlushedPrefix.length)
        } else {
            pendingFlushedPrefix = ""
            next.text
        }

        currentFieldValue = EMPTY_VALUE
        pendingFlushedPrefix = next.text
        resetGeneration++

        if (rawDelta.isEmpty()) {
            return TerminalImeTextChange(
                nextFieldValue = EMPTY_VALUE,
                bytesToSend = null,
                resetGeneration = resetGeneration,
            )
        }

        val normalized = normalizeTerminalNewlines(rawDelta)
        val bytesToSend = if (normalized == TERMINAL_ENTER) {
            emitStandaloneNewlineCommit(rawDelta)
        } else {
            if (normalized.endsWith('\r')) {
                lastEnterSource = TerminalEnterSource.NEWLINE_COMMIT
                lastEnterAction = null
                lastEnterTimestampMs = nowMs()
                lastEnterEndedWithRawCr = rawDelta.endsWith('\r') && !rawDelta.endsWith("\r\n")
            } else {
                clearEnterDedup()
            }
            normalized
        }

        return TerminalImeTextChange(
            nextFieldValue = EMPTY_VALUE,
            bytesToSend = bytesToSend,
            resetGeneration = resetGeneration,
        )
    }

    /** Called from a post-composition `SideEffect` once the field is synced back to empty text. */
    fun onFieldSyncedToEmpty(syncedGeneration: Int) {
        if (syncedGeneration == resetGeneration && currentFieldValue.text.isEmpty()) {
            pendingFlushedPrefix = ""
        }
    }

    /** Handles an IME editor action (`onSend`/`onDone`/`onGo`/etc. or fallback raw editor action). */
    fun onImeAction(action: TerminalImeAction): String? {
        if (hasActiveComposition) return null
        val now = nowMs()
        if (isWithinDedupWindow(now) && lastEnterSource != null) {
            if (lastEnterSource != TerminalEnterSource.IME_ACTION || lastEnterAction != action) {
                return null
            }
        }
        lastEnterSource = TerminalEnterSource.IME_ACTION
        lastEnterAction = action
        lastEnterTimestampMs = now
        lastEnterEndedWithRawCr = false
        return TERMINAL_ENTER
    }

    /** Handles an Android `ACTION_DOWN` key event from either `InputConnection` or Compose key input. */
    fun onKeyDown(
        keyCode: Int,
        isRepeat: Boolean = false,
    ): TerminalImeKeyResult = when (keyCode) {
        AndroidKeyEvent.KEYCODE_DEL -> {
            if (hasPendingText) {
                TerminalImeKeyResult(consumed = false)
            } else {
                clearEnterDedup()
                TerminalImeKeyResult(consumed = true, bytesToSend = TERMINAL_BACKSPACE)
            }
        }
        AndroidKeyEvent.KEYCODE_ENTER,
        AndroidKeyEvent.KEYCODE_NUMPAD_ENTER,
        -> {
            if (hasPendingText || hasActiveComposition) {
                consumeNextEnterKeyUp = false
                TerminalImeKeyResult(consumed = false)
            } else {
                consumeNextEnterKeyUp = true
                val now = nowMs()
                val duplicate = !isRepeat &&
                    isWithinDedupWindow(now) &&
                    lastEnterSource != null &&
                    lastEnterSource != TerminalEnterSource.KEY_EVENT
                if (duplicate) {
                    TerminalImeKeyResult(consumed = true, bytesToSend = null)
                } else {
                    lastEnterSource = TerminalEnterSource.KEY_EVENT
                    lastEnterAction = null
                    lastEnterTimestampMs = now
                    lastEnterEndedWithRawCr = false
                    TerminalImeKeyResult(consumed = true, bytesToSend = TERMINAL_ENTER)
                }
            }
        }
        else -> TerminalImeKeyResult(consumed = false)
    }

    /** Consumes the paired `ACTION_UP` for an Enter key press that was handled on `ACTION_DOWN`. */
    fun onKeyUp(keyCode: Int): Boolean {
        if (keyCode == AndroidKeyEvent.KEYCODE_ENTER ||
            keyCode == AndroidKeyEvent.KEYCODE_NUMPAD_ENTER
        ) {
            if (consumeNextEnterKeyUp) {
                consumeNextEnterKeyUp = false
                return true
            }
        }
        return false
    }

    /** Handles legacy/third-party `ACTION_MULTIPLE` Enter or newline-bearing key events. */
    fun onKeyMultiple(
        keyCode: Int,
        characters: String?,
        repeatCount: Int = 0,
    ): TerminalImeKeyResult {
        if (hasPendingText || hasActiveComposition) {
            return TerminalImeKeyResult(consumed = false)
        }
        if (keyCode == AndroidKeyEvent.KEYCODE_ENTER ||
            keyCode == AndroidKeyEvent.KEYCODE_NUMPAD_ENTER
        ) {
            val count = repeatCount.coerceAtLeast(1)
            val now = nowMs()
            val duplicate = count == 1 &&
                isWithinDedupWindow(now) &&
                lastEnterSource != null &&
                lastEnterSource != TerminalEnterSource.KEY_EVENT
            if (duplicate) {
                return TerminalImeKeyResult(consumed = true, bytesToSend = null)
            }
            lastEnterSource = TerminalEnterSource.KEY_EVENT
            lastEnterAction = null
            lastEnterTimestampMs = now
            lastEnterEndedWithRawCr = false
            return TerminalImeKeyResult(consumed = true, bytesToSend = TERMINAL_ENTER.repeat(count))
        }
        if (!characters.isNullOrEmpty() && containsLineBreak(characters)) {
            val normalized = normalizeTerminalNewlines(characters)
            val now = nowMs()
            if (normalized == TERMINAL_ENTER) {
                val duplicate = isWithinDedupWindow(now) &&
                    lastEnterSource != null &&
                    lastEnterSource != TerminalEnterSource.KEY_EVENT
                if (duplicate) {
                    return TerminalImeKeyResult(consumed = true, bytesToSend = null)
                }
                lastEnterSource = TerminalEnterSource.KEY_EVENT
                lastEnterAction = null
                lastEnterTimestampMs = now
                lastEnterEndedWithRawCr = false
                return TerminalImeKeyResult(consumed = true, bytesToSend = TERMINAL_ENTER)
            }
            if (normalized.endsWith('\r')) {
                lastEnterSource = TerminalEnterSource.KEY_EVENT
                lastEnterAction = null
                lastEnterTimestampMs = now
                lastEnterEndedWithRawCr = false
            } else {
                clearEnterDedup()
            }
            return TerminalImeKeyResult(consumed = true, bytesToSend = normalized)
        }
        return TerminalImeKeyResult(consumed = false)
    }

    /** Notifies the controller that an auxiliary toolbar button sent terminal input directly. */
    fun onExternalKeySent() {
        clearEnterDedup()
    }

    /** Clears pending composition, flushed-prefix tracking, and Enter dedup state. */
    fun reset() {
        currentFieldValue = EMPTY_VALUE
        pendingFlushedPrefix = ""
        consumeNextEnterKeyUp = false
        clearEnterDedup()
    }

    private fun emitStandaloneNewlineCommit(rawText: String): String? {
        val now = nowMs()
        if (isWithinDedupWindow(now) && lastEnterSource != null) {
            if (lastEnterSource != TerminalEnterSource.NEWLINE_COMMIT) {
                return null
            }
            if (lastEnterEndedWithRawCr && rawText == "\n") {
                lastEnterEndedWithRawCr = false
                return null
            }
        }
        lastEnterSource = TerminalEnterSource.NEWLINE_COMMIT
        lastEnterAction = null
        lastEnterTimestampMs = now
        lastEnterEndedWithRawCr = rawText == "\r"
        return TERMINAL_ENTER
    }

    private fun isWithinDedupWindow(now: Long): Boolean {
        val prev = lastEnterTimestampMs
        if (prev == Long.MIN_VALUE) return false
        val delta = now - prev
        return delta in 0L..crossChannelDedupWindowMs
    }

    private fun clearEnterDedup() {
        lastEnterSource = null
        lastEnterAction = null
        lastEnterTimestampMs = Long.MIN_VALUE
        lastEnterEndedWithRawCr = false
    }

    companion object {
        internal const val DEFAULT_CROSS_CHANNEL_DEDUP_WINDOW_MS: Long = 120L
        private val EMPTY_VALUE = TextFieldValue("")
    }
}

@Suppress("DEPRECATION")
private fun isActionMultiple(action: Int): Boolean = action == AndroidKeyEvent.ACTION_MULTIPLE

@Suppress("DEPRECATION")
private fun keyEventCharacters(event: AndroidKeyEvent): String? = event.characters

/**
 * Wraps Compose's `RecordingInputConnection` so IME editor actions that Compose drops
 * (`IME_ACTION_UNSPECIFIED`, `IME_ACTION_NONE`, or unmasked/vendor codes) and direct IME
 * `sendKeyEvent` Enter presses still route reliably through [TerminalImeInputController].
 */
internal class TerminalImeInputConnectionWrapper(
    target: InputConnection,
    private val controller: TerminalImeInputController,
    private val onSendBytes: (String) -> Unit,
) : InputConnectionWrapper(target, true) {
    override fun performEditorAction(editorAction: Int): Boolean {
        val handled = super.performEditorAction(editorAction)
        if (handled && !isHandledByComposeKeyboardActions(editorAction)) {
            controller.onImeAction(classifyEditorAction(editorAction))?.let(onSendBytes)
        }
        return handled
    }

    override fun sendKeyEvent(event: AndroidKeyEvent?): Boolean {
        if (event != null) {
            when (event.action) {
                AndroidKeyEvent.ACTION_DOWN -> {
                    if (event.keyCode == AndroidKeyEvent.KEYCODE_ENTER ||
                        event.keyCode == AndroidKeyEvent.KEYCODE_NUMPAD_ENTER
                    ) {
                        val result = controller.onKeyDown(
                            keyCode = event.keyCode,
                            isRepeat = event.repeatCount > 0,
                        )
                        if (result.consumed) {
                            result.bytesToSend?.let(onSendBytes)
                            return true
                        }
                    }
                }
                AndroidKeyEvent.ACTION_UP -> {
                    if (controller.onKeyUp(event.keyCode)) {
                        return true
                    }
                }
                else -> if (isActionMultiple(event.action)) {
                    val result = controller.onKeyMultiple(
                        keyCode = event.keyCode,
                        characters = keyEventCharacters(event),
                        repeatCount = event.repeatCount,
                    )
                    if (result.consumed) {
                        result.bytesToSend?.let(onSendBytes)
                        return true
                    }
                }
            }
        }
        return super.sendKeyEvent(event)
    }
}

/**
 * Invisible direct keyboard receiver for the live terminal viewport.
 *
 * Isolates IME state recompositions (`fieldValue`, `resetGeneration`) from the surrounding
 * surface screen while preserving active Chinese/CJK compositions and unifying Enter handling
 * across soft keyboards and hardware keys.
 */
@OptIn(ExperimentalComposeUiApi::class)
@Composable
internal fun TerminalHiddenImeField(
    controller: TerminalImeInputController,
    focusRequester: FocusRequester,
    hasStickyModifier: Boolean,
    clearEpoch: Int,
    onSendBytes: (String) -> Unit,
    modifier: Modifier = Modifier,
    onFocusChanged: (Boolean) -> Unit = {},
) {
    var fieldValue by remember(controller, clearEpoch) { mutableStateOf(TextFieldValue("")) }
    var resetGeneration by remember(controller, clearEpoch) {
        mutableIntStateOf(controller.currentResetGeneration)
    }
    val latestHasStickyModifier by rememberUpdatedState(hasStickyModifier)
    val latestOnSendBytes by rememberUpdatedState(onSendBytes)
    val latestOnFocusChanged by rememberUpdatedState(onFocusChanged)

    DisposableEffect(controller) {
        onDispose { controller.reset() }
    }
    DisposableEffect(Unit) {
        onDispose { latestOnFocusChanged(false) }
    }

    val currentResetGen = resetGeneration
    val submitImeAction: (TerminalImeAction) -> Unit = remember(controller) {
        { action ->
            controller.onImeAction(action)?.let { latestOnSendBytes(it) }
        }
    }

    val platformInterceptor = remember(controller) {
        PlatformTextInputInterceptor { request, nextHandler ->
            nextHandler.startInputMethod { outAttributes ->
                val base = request.createInputConnection(outAttributes)
                TerminalImeInputConnectionWrapper(
                    target = base,
                    controller = controller,
                    onSendBytes = { latestOnSendBytes(it) },
                )
            }
        }
    }

    InterceptPlatformTextInput(interceptor = platformInterceptor) {
        BasicTextField(
            value = fieldValue,
            onValueChange = { next ->
                val result = controller.onTextFieldValueChange(
                    next = next,
                    hasStickyModifier = latestHasStickyModifier,
                )
                fieldValue = result.nextFieldValue
                resetGeneration = result.resetGeneration
                result.bytesToSend?.let { latestOnSendBytes(it) }
            },
            singleLine = true,
            textStyle = TextStyle(color = Color.Transparent),
            cursorBrush = SolidColor(Color.Transparent),
            keyboardOptions = KeyboardOptions(
                autoCorrectEnabled = false,
                imeAction = ImeAction.Send,
            ),
            keyboardActions = KeyboardActions(
                onSend = { submitImeAction(TerminalImeAction.SEND) },
                onDone = { submitImeAction(TerminalImeAction.DONE) },
                onGo = { submitImeAction(TerminalImeAction.GO) },
                onNext = { submitImeAction(TerminalImeAction.NEXT) },
                onPrevious = { submitImeAction(TerminalImeAction.PREVIOUS) },
                onSearch = { submitImeAction(TerminalImeAction.SEARCH) },
            ),
            modifier = modifier
                .size(1.dp)
                .alpha(0f)
                .focusRequester(focusRequester)
                .onFocusChanged { latestOnFocusChanged(it.isFocused) }
                .onPreviewKeyEvent { event ->
                    val native = event.nativeKeyEvent
                    when (native.action) {
                        AndroidKeyEvent.ACTION_DOWN -> {
                            val result = controller.onKeyDown(
                                keyCode = native.keyCode,
                                isRepeat = native.repeatCount > 0,
                            )
                            if (result.consumed) {
                                result.bytesToSend?.let { latestOnSendBytes(it) }
                                true
                            } else {
                                false
                            }
                        }
                        AndroidKeyEvent.ACTION_UP -> controller.onKeyUp(native.keyCode)
                        else -> if (isActionMultiple(native.action)) {
                            val result = controller.onKeyMultiple(
                                keyCode = native.keyCode,
                                characters = keyEventCharacters(native),
                                repeatCount = native.repeatCount,
                            )
                            if (result.consumed) {
                                result.bytesToSend?.let { latestOnSendBytes(it) }
                                true
                            } else {
                                false
                            }
                        } else {
                            false
                        }
                    }
                },
        )
    }

    SideEffect {
        if (fieldValue.text.isEmpty()) {
            controller.onFieldSyncedToEmpty(currentResetGen)
        }
    }
}
