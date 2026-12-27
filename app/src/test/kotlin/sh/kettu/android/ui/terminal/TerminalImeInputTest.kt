package cn.sparkon.tutti.ui.terminal

import android.view.KeyCharacterMap
import android.view.KeyEvent
import android.view.inputmethod.EditorInfo
import androidx.compose.ui.text.TextRange
import androidx.compose.ui.text.input.TextFieldValue
import org.junit.jupiter.api.Assertions.assertEquals
import org.junit.jupiter.api.Assertions.assertFalse
import org.junit.jupiter.api.Assertions.assertNull
import org.junit.jupiter.api.Assertions.assertTrue
import org.junit.jupiter.api.Test

class TerminalImeInputTest {

    @Test
    fun `normalizeTerminalNewlines converts LF, CRLF, and Unicode line breaks to single CR`() {
        assertEquals("", normalizeTerminalNewlines(""))
        assertEquals("echo hello", normalizeTerminalNewlines("echo hello"))
        assertEquals("\r", normalizeTerminalNewlines("\n"))
        assertEquals("\r", normalizeTerminalNewlines("\r"))
        assertEquals("\r", normalizeTerminalNewlines("\r\n"))
        assertEquals("echo hello\r", normalizeTerminalNewlines("echo hello\n"))
        assertEquals("echo hello\r", normalizeTerminalNewlines("echo hello\r\n"))
        assertEquals("echo a\recho b\r", normalizeTerminalNewlines("echo a\necho b\r\n"))
        assertEquals("\r\r", normalizeTerminalNewlines("\r\n\r\n"))
        assertEquals("\r\r", normalizeTerminalNewlines("\n\n"))
        assertEquals("你好\r", normalizeTerminalNewlines("你好\u2028"))
        assertEquals("a\rb\rc", normalizeTerminalNewlines("a\u0085b\u2029c"))
    }

    @Test
    fun `editor action classification and Compose routing cover standard and fallback actions`() {
        assertEquals(TerminalImeAction.SEND, classifyEditorAction(EditorInfo.IME_ACTION_SEND))
        assertEquals(TerminalImeAction.DONE, classifyEditorAction(EditorInfo.IME_ACTION_DONE))
        assertEquals(TerminalImeAction.GO, classifyEditorAction(EditorInfo.IME_ACTION_GO))
        assertEquals(TerminalImeAction.NEXT, classifyEditorAction(EditorInfo.IME_ACTION_NEXT))
        assertEquals(TerminalImeAction.PREVIOUS, classifyEditorAction(EditorInfo.IME_ACTION_PREVIOUS))
        assertEquals(TerminalImeAction.SEARCH, classifyEditorAction(EditorInfo.IME_ACTION_SEARCH))
        assertEquals(TerminalImeAction.UNSPECIFIED, classifyEditorAction(EditorInfo.IME_ACTION_UNSPECIFIED))
        assertEquals(TerminalImeAction.NONE, classifyEditorAction(EditorInfo.IME_ACTION_NONE))
        // Unmasked IME options (e.g. SEND | IME_FLAG_NO_EXTRACT_UI) still classify properly
        val unmaskedSend = EditorInfo.IME_ACTION_SEND or EditorInfo.IME_FLAG_NO_EXTRACT_UI
        assertEquals(TerminalImeAction.SEND, classifyEditorAction(unmaskedSend))

        assertTrue(isHandledByComposeKeyboardActions(EditorInfo.IME_ACTION_SEND))
        assertTrue(isHandledByComposeKeyboardActions(EditorInfo.IME_ACTION_DONE))
        assertTrue(isHandledByComposeKeyboardActions(EditorInfo.IME_ACTION_GO))
        assertTrue(isHandledByComposeKeyboardActions(EditorInfo.IME_ACTION_NEXT))
        assertTrue(isHandledByComposeKeyboardActions(EditorInfo.IME_ACTION_PREVIOUS))
        assertTrue(isHandledByComposeKeyboardActions(EditorInfo.IME_ACTION_SEARCH))

        assertFalse(isHandledByComposeKeyboardActions(EditorInfo.IME_ACTION_UNSPECIFIED))
        assertFalse(isHandledByComposeKeyboardActions(EditorInfo.IME_ACTION_NONE))
        assertFalse(isHandledByComposeKeyboardActions(unmaskedSend))
    }

    @Test
    fun `all IME editor actions submit terminal CR when no composition is active`() {
        var now = 1_000L
        val controller = TerminalImeInputController(nowMs = { now })

        for (action in TerminalImeAction.entries) {
            now += 500L
            assertEquals(TERMINAL_ENTER, controller.onImeAction(action), "Expected CR for $action")
        }
    }

    @Test
    fun `newline commits from soft keyboards emit CR and allow consecutive Enter presses`() {
        var now = 1_000L
        val controller = TerminalImeInputController(nowMs = { now })

        val first = controller.onTextFieldValueChange(TextFieldValue("\n", TextRange(1)))
        assertEquals(TERMINAL_ENTER, first.bytesToSend)
        assertEquals("", first.nextFieldValue.text)
        controller.onFieldSyncedToEmpty(first.resetGeneration)

        // Consecutive identical '\n' commit must not be dropped (regression vs BasicTextField(String))
        now += 50L
        val second = controller.onTextFieldValueChange(TextFieldValue("\n", TextRange(1)))
        assertEquals(TERMINAL_ENTER, second.bytesToSend)
        assertEquals("", second.nextFieldValue.text)
        controller.onFieldSyncedToEmpty(second.resetGeneration)

        // CRLF commit emits exactly one CR
        now += 50L
        val crlf = controller.onTextFieldValueChange(TextFieldValue("\r\n", TextRange(2)))
        assertEquals(TERMINAL_ENTER, crlf.bytesToSend)
        controller.onFieldSyncedToEmpty(crlf.resetGeneration)
    }

    @Test
    fun `Enter and NumPadEnter key events send CR once and consume paired KeyUp`() {
        var now = 1_000L
        val controller = TerminalImeInputController(nowMs = { now })

        val downEnter = controller.onKeyDown(KeyEvent.KEYCODE_ENTER)
        assertTrue(downEnter.consumed)
        assertEquals(TERMINAL_ENTER, downEnter.bytesToSend)
        assertTrue(controller.onKeyUp(KeyEvent.KEYCODE_ENTER))
        // Extra unpaired KeyUp is not consumed and never triggers Enter
        assertFalse(controller.onKeyUp(KeyEvent.KEYCODE_ENTER))

        now += 200L
        val downNumPad = controller.onKeyDown(KeyEvent.KEYCODE_NUMPAD_ENTER)
        assertTrue(downNumPad.consumed)
        assertEquals(TERMINAL_ENTER, downNumPad.bytesToSend)
        assertTrue(controller.onKeyUp(KeyEvent.KEYCODE_NUMPAD_ENTER))

        // Hardware key repeat emits repeated CR
        now += 30L
        val repeatEnter = controller.onKeyDown(KeyEvent.KEYCODE_ENTER, isRepeat = true)
        assertTrue(repeatEnter.consumed)
        assertEquals(TERMINAL_ENTER, repeatEnter.bytesToSend)
    }

    @Test
    fun `ACTION_MULTIPLE key events with Enter or newline characters submit CR`() {
        var now = 1_000L
        val controller = TerminalImeInputController(nowMs = { now })

        val enterMulti = controller.onKeyMultiple(KeyEvent.KEYCODE_ENTER, characters = null, repeatCount = 1)
        assertTrue(enterMulti.consumed)
        assertEquals(TERMINAL_ENTER, enterMulti.bytesToSend)

        now += 250L
        val charNewline = controller.onKeyMultiple(KeyEvent.KEYCODE_UNKNOWN, characters = "\n")
        assertTrue(charNewline.consumed)
        assertEquals(TERMINAL_ENTER, charNewline.bytesToSend)

        now += 250L
        val textWithNewline = controller.onKeyMultiple(KeyEvent.KEYCODE_UNKNOWN, characters = "echo hi\r\n")
        assertTrue(textWithNewline.consumed)
        assertEquals("echo hi\r", textWithNewline.bytesToSend)
    }

    @Test
    fun `cross-channel duplicate Enter signals from a single tap emit CR only once`() {
        // 1. commitText("\n") followed by performEditorAction(SEND)
        run {
            var now = 1_000L
            val c = TerminalImeInputController(nowMs = { now })
            val commit = c.onTextFieldValueChange(TextFieldValue("\n", TextRange(1)))
            assertEquals(TERMINAL_ENTER, commit.bytesToSend)
            c.onFieldSyncedToEmpty(commit.resetGeneration)

            now += 15L
            assertNull(c.onImeAction(TerminalImeAction.SEND))
        }

        // 2. performEditorAction(DONE) followed by commitText("\n")
        run {
            var now = 1_000L
            val c = TerminalImeInputController(nowMs = { now })
            assertEquals(TERMINAL_ENTER, c.onImeAction(TerminalImeAction.DONE))

            now += 20L
            val commit = c.onTextFieldValueChange(TextFieldValue("\n", TextRange(1)))
            assertNull(commit.bytesToSend)
            assertEquals("", commit.nextFieldValue.text)
        }

        // 3. KeyDown(KEYCODE_ENTER) followed by performEditorAction(SEND) and commitText("\n")
        run {
            var now = 1_000L
            val c = TerminalImeInputController(nowMs = { now })
            val key = c.onKeyDown(KeyEvent.KEYCODE_ENTER)
            assertTrue(key.consumed)
            assertEquals(TERMINAL_ENTER, key.bytesToSend)

            now += 10L
            assertNull(c.onImeAction(TerminalImeAction.SEND))
            now += 10L
            assertNull(c.onTextFieldValueChange(TextFieldValue("\n", TextRange(1))).bytesToSend)
        }

        // 4. performEditorAction(SEND) followed by KeyDown(KEYCODE_NUMPAD_ENTER)
        run {
            var now = 1_000L
            val c = TerminalImeInputController(nowMs = { now })
            assertEquals(TERMINAL_ENTER, c.onImeAction(TerminalImeAction.SEND))

            now += 10L
            val key = c.onKeyDown(KeyEvent.KEYCODE_NUMPAD_ENTER)
            assertTrue(key.consumed)
            assertNull(key.bytesToSend)
            assertTrue(c.onKeyUp(KeyEvent.KEYCODE_NUMPAD_ENTER))
        }

        // 5. commitText("echo hello\n") followed by performEditorAction(SEND)
        run {
            var now = 1_000L
            val c = TerminalImeInputController(nowMs = { now })
            val commit = c.onTextFieldValueChange(TextFieldValue("echo hello\n", TextRange(11)))
            assertEquals("echo hello\r", commit.bytesToSend)
            c.onFieldSyncedToEmpty(commit.resetGeneration)

            now += 15L
            assertNull(c.onImeAction(TerminalImeAction.SEND))
        }

        // 6. Split CRLF ("\r" then "\n") from two consecutive commitText calls
        run {
            var now = 1_000L
            val c = TerminalImeInputController(nowMs = { now })
            val cr = c.onTextFieldValueChange(TextFieldValue("\r", TextRange(1)))
            assertEquals(TERMINAL_ENTER, cr.bytesToSend)
            c.onFieldSyncedToEmpty(cr.resetGeneration)

            now += 5L
            val lf = c.onTextFieldValueChange(TextFieldValue("\n", TextRange(1)))
            assertNull(lf.bytesToSend)
            c.onFieldSyncedToEmpty(lf.resetGeneration)

            // Subsequent deliberate "\n" after split CRLF emits normally
            now += 20L
            val nextEnter = c.onTextFieldValueChange(TextFieldValue("\n", TextRange(1)))
            assertEquals(TERMINAL_ENTER, nextEnter.bytesToSend)
        }

        // 7. Multi-action burst (SEND + DONE) from one tap
        run {
            var now = 1_000L
            val c = TerminalImeInputController(nowMs = { now })
            assertEquals(TERMINAL_ENTER, c.onImeAction(TerminalImeAction.SEND))
            now += 10L
            assertNull(c.onImeAction(TerminalImeAction.DONE))
        }
    }

    @Test
    fun `intervening text, window expiry, same-action double tap, and toolbar Enter all emit CR`() {
        var now = 1_000L
        val controller = TerminalImeInputController(nowMs = { now })

        // Cross-channel works again after dedup window expires
        assertEquals(TERMINAL_ENTER, controller.onImeAction(TerminalImeAction.SEND))
        now += TerminalImeInputController.DEFAULT_CROSS_CHANNEL_DEDUP_WINDOW_MS + 1L
        val afterWindow = controller.onTextFieldValueChange(TextFieldValue("\n", TextRange(1)))
        assertEquals(TERMINAL_ENTER, afterWindow.bytesToSend)
        controller.onFieldSyncedToEmpty(afterWindow.resetGeneration)

        // Intervening normal text clears dedup immediately even inside window
        now += 10L
        val typedY = controller.onTextFieldValueChange(TextFieldValue("y", TextRange(1)))
        assertEquals("y", typedY.bytesToSend)
        controller.onFieldSyncedToEmpty(typedY.resetGeneration)

        now += 10L
        assertEquals(TERMINAL_ENTER, controller.onImeAction(TerminalImeAction.SEND))

        // Deliberate rapid double-tap on the same IME action emits twice
        now += 40L
        assertEquals(TERMINAL_ENTER, controller.onImeAction(TerminalImeAction.SEND))

        // Toolbar key clears IME dedup so immediate IME Enter on any channel still fires
        controller.onExternalKeySent()
        now += 5L
        val keyAfterToolbar = controller.onKeyDown(KeyEvent.KEYCODE_ENTER)
        assertTrue(keyAfterToolbar.consumed)
        assertEquals(TERMINAL_ENTER, keyAfterToolbar.bytesToSend)
    }

    @Test
    fun `Chinese Pinyin composition and candidate confirmation do not leak pre-edit or trigger Enter`() {
        var now = 1_000L
        val controller = TerminalImeInputController(nowMs = { now })

        // 1. User types Pinyin "ni'hao" while IME keeps an active composition range
        val composing = controller.onTextFieldValueChange(
            TextFieldValue("ni'hao", TextRange(6), composition = TextRange(0, 6)),
        )
        assertNull(composing.bytesToSend)
        assertEquals("ni'hao", composing.nextFieldValue.text)
        assertTrue(controller.hasActiveComposition)
        assertTrue(controller.hasPendingText)

        // 2. While composing, Backspace/Enter key events and IME actions must NOT send PTY bytes
        val delWhileComposing = controller.onKeyDown(KeyEvent.KEYCODE_DEL)
        assertFalse(delWhileComposing.consumed)
        assertNull(delWhileComposing.bytesToSend)

        val enterWhileComposing = controller.onKeyDown(KeyEvent.KEYCODE_ENTER)
        assertFalse(enterWhileComposing.consumed)
        assertNull(enterWhileComposing.bytesToSend)

        val numPadWhileComposing = controller.onKeyDown(KeyEvent.KEYCODE_NUMPAD_ENTER)
        assertFalse(numPadWhileComposing.consumed)
        assertNull(numPadWhileComposing.bytesToSend)

        assertNull(controller.onImeAction(TerminalImeAction.SEND))
        assertNull(controller.onImeAction(TerminalImeAction.DONE))

        // 3. Confirming Chinese candidate ("你好") commits text ONLY without submitting Enter
        now += 50L
        val confirmed = controller.onTextFieldValueChange(
            TextFieldValue("你好", TextRange(2), composition = null),
        )
        assertEquals("你好", confirmed.bytesToSend)
        assertEquals("", confirmed.nextFieldValue.text)
        assertFalse(controller.hasActiveComposition)
        assertFalse(controller.hasPendingText)
        controller.onFieldSyncedToEmpty(confirmed.resetGeneration)

        // 4. Confirming raw Latin Pinyin ("echo") via Enter in Chinese IME also commits without CR
        now += 50L
        val composingCmd = controller.onTextFieldValueChange(
            TextFieldValue("echo", TextRange(4), composition = TextRange(0, 4)),
        )
        assertNull(composingCmd.bytesToSend)
        val confirmedLatin = controller.onTextFieldValueChange(
            TextFieldValue("echo", TextRange(4), composition = null),
        )
        assertEquals("echo", confirmedLatin.bytesToSend)
        controller.onFieldSyncedToEmpty(confirmedLatin.resetGeneration)

        // 5. Pressing Enter AFTER composition is confirmed submits CR once
        now += 20L
        assertEquals(TERMINAL_ENTER, controller.onImeAction(TerminalImeAction.UNSPECIFIED))
    }

    @Test
    fun `cancelling composition back to empty restores Backspace and Enter handling`() {
        val controller = TerminalImeInputController(nowMs = { 1_000L })

        val composing = controller.onTextFieldValueChange(
            TextFieldValue("n", TextRange(1), composition = TextRange(0, 1)),
        )
        assertNull(composing.bytesToSend)
        assertTrue(controller.hasActiveComposition)

        val cleared = controller.onTextFieldValueChange(TextFieldValue("", TextRange(0), composition = null))
        assertNull(cleared.bytesToSend)
        assertFalse(controller.hasActiveComposition)
        assertFalse(controller.hasPendingText)

        val backspace = controller.onKeyDown(KeyEvent.KEYCODE_DEL)
        assertTrue(backspace.consumed)
        assertEquals(TERMINAL_BACKSPACE, backspace.bytesToSend)
    }

    @Test
    fun `collapsed composition range and sticky modifiers forward bytes immediately`() {
        val controller = TerminalImeInputController(nowMs = { 1_000L })

        // Collapsed TextRange(4, 4) is not an active composition
        val collapsed = controller.onTextFieldValueChange(
            TextFieldValue("ls -", TextRange(4), composition = TextRange(4, 4)),
        )
        assertEquals("ls -", collapsed.bytesToSend)
        controller.onFieldSyncedToEmpty(collapsed.resetGeneration)

        // Active sticky Ctrl/Alt/Shift flushes immediately even if IME set a composing range
        val stickyChar = controller.onTextFieldValueChange(
            next = TextFieldValue("d", TextRange(1), composition = TextRange(0, 1)),
            hasStickyModifier = true,
        )
        assertEquals("d", stickyChar.bytesToSend)
        assertEquals("", stickyChar.nextFieldValue.text)
        assertFalse(controller.hasActiveComposition)
    }

    @Test
    fun `same-frame burst commits before Compose resets EditProcessor emit only the delta`() {
        var now = 1_000L
        val controller = TerminalImeInputController(nowMs = { now })

        // Call 1 commits "echo" (recomposition has not synced field to empty yet)
        val first = controller.onTextFieldValueChange(TextFieldValue("echo", TextRange(4)))
        assertEquals("echo", first.bytesToSend)

        // Call 2 in the same frame appends "\n" onto un-reset buffer -> "echo\n"
        now += 2L
        val second = controller.onTextFieldValueChange(TextFieldValue("echo\n", TextRange(5)))
        assertEquals(TERMINAL_ENTER, second.bytesToSend)

        // Stale sync from first generation does not clear newer prefix
        controller.onFieldSyncedToEmpty(first.resetGeneration)

        // Call 3 in the same frame appends "a" onto "echo\n" -> "echo\na"
        now += 2L
        val third = controller.onTextFieldValueChange(TextFieldValue("echo\na", TextRange(6)))
        assertEquals("a", third.bytesToSend)

        // Latest sync clears flushed prefix so next "a" emits normally
        controller.onFieldSyncedToEmpty(third.resetGeneration)
        now += 20L
        val fourth = controller.onTextFieldValueChange(TextFieldValue("a", TextRange(1)))
        assertEquals("a", fourth.bytesToSend)
    }

    @Test
    fun `same-frame commit followed by Chinese composition strips already-sent prefix on commit`() {
        val controller = TerminalImeInputController(nowMs = { 1_000L })

        val prefix = controller.onTextFieldValueChange(TextFieldValue("a", TextRange(1)))
        assertEquals("a", prefix.bytesToSend)

        // Before recomposition resets "a", IME starts composing "ni" after "a"
        val composing = controller.onTextFieldValueChange(
            TextFieldValue("ani", TextRange(3), composition = TextRange(1, 3)),
        )
        assertNull(composing.bytesToSend)
        assertTrue(controller.hasActiveComposition)

        // Candidate "你" replaces composing span -> buffer is "a你"; only "你" should be sent
        val committed = controller.onTextFieldValueChange(
            TextFieldValue("a你", TextRange(2), composition = null),
        )
        assertEquals("你", committed.bytesToSend)
        controller.onFieldSyncedToEmpty(committed.resetGeneration)
    }

    @Test
    fun `reset clears composition, flushed prefix, Enter dedup, and pending KeyUp state`() {
        var now = 1_000L
        val controller = TerminalImeInputController(nowMs = { now })

        val down = controller.onKeyDown(KeyEvent.KEYCODE_ENTER)
        assertEquals(TERMINAL_ENTER, down.bytesToSend)

        controller.reset()

        // Pending KeyUp was cleared by reset
        assertFalse(controller.onKeyUp(KeyEvent.KEYCODE_ENTER))
        // Cross-channel Enter immediately after reset is not suppressed
        now += 5L
        assertEquals(TERMINAL_ENTER, controller.onImeAction(TerminalImeAction.SEND))

        // Active composition is cleared by reset (e.g. tapping toolbar ^C)
        controller.onTextFieldValueChange(
            TextFieldValue("nihao", TextRange(5), composition = TextRange(0, 5)),
        )
        assertTrue(controller.hasActiveComposition)
        controller.reset()
        assertFalse(controller.hasActiveComposition)
        assertFalse(controller.hasPendingText)
    }

    @Test
    fun `TerminalHardwareKeyController maps printable keys, Space, Enter, and consumes paired KeyUp`() {
        val hw = TerminalHardwareKeyController()

        val letterA = hw.onKeyDown(KeyEvent.KEYCODE_A, metaState = 0, unicodeChar = 'a'.code)
        assertTrue(letterA.consumed)
        assertEquals("a", letterA.bytesToSend)
        assertFalse(letterA.rawImmediate)
        assertTrue(hw.onKeyUp(KeyEvent.KEYCODE_A))
        assertFalse(hw.onKeyUp(KeyEvent.KEYCODE_A))

        val upperA = hw.onKeyDown(
            KeyEvent.KEYCODE_A,
            metaState = KeyEvent.META_SHIFT_ON or KeyEvent.META_SHIFT_LEFT_ON,
            unicodeChar = 'A'.code,
        )
        assertTrue(upperA.consumed)
        assertEquals("A", upperA.bytesToSend)
        assertTrue(hw.onKeyUp(KeyEvent.KEYCODE_A))

        val space = hw.onKeyDown(KeyEvent.KEYCODE_SPACE, metaState = 0, unicodeChar = ' '.code)
        assertTrue(space.consumed)
        assertEquals(" ", space.bytesToSend)
        assertTrue(hw.onKeyUp(KeyEvent.KEYCODE_SPACE))

        val enter = hw.onKeyDown(KeyEvent.KEYCODE_ENTER, metaState = 0, unicodeChar = '\n'.code)
        assertTrue(enter.consumed)
        assertEquals(TERMINAL_ENTER, enter.bytesToSend)
        assertTrue(hw.onKeyUp(KeyEvent.KEYCODE_ENTER))

        val backspace = hw.onKeyDown(KeyEvent.KEYCODE_DEL, metaState = 0, unicodeChar = 0)
        assertTrue(backspace.consumed)
        assertEquals(TERMINAL_BACKSPACE, backspace.bytesToSend)
        assertTrue(hw.onKeyUp(KeyEvent.KEYCODE_DEL))
    }

    @Test
    fun `TerminalHardwareKeyController encodes Ctrl, Alt, Tab, Escape, arrows, and dead keys`() {
        val hw = TerminalHardwareKeyController(
            combineDeadChar = { accent, ch ->
                if (accent == 0x0301 && ch == 'e'.code) 'é'.code else 0
            },
        )

        val ctrlC = hw.onKeyDown(
            keyCode = KeyEvent.KEYCODE_C,
            metaState = KeyEvent.META_CTRL_ON or KeyEvent.META_CTRL_LEFT_ON,
            unicodeChar = 0,
            unmaskedUnicodeChar = 'c'.code,
        )
        assertTrue(ctrlC.consumed)
        assertTrue(ctrlC.rawImmediate)
        assertEquals("\u0003", ctrlC.bytesToSend)

        val altF = hw.onKeyDown(
            keyCode = KeyEvent.KEYCODE_F,
            metaState = KeyEvent.META_ALT_ON or KeyEvent.META_ALT_LEFT_ON,
            unicodeChar = 0,
            unmaskedUnicodeChar = 'f'.code,
        )
        assertTrue(altF.consumed)
        assertTrue(altF.rawImmediate)
        assertEquals("\u001Bf", altF.bytesToSend)

        // Right-Alt (AltGr) producing a distinct localized character forwards that character.
        val altGrEuro = hw.onKeyDown(
            keyCode = KeyEvent.KEYCODE_E,
            metaState = KeyEvent.META_ALT_ON or KeyEvent.META_ALT_RIGHT_ON,
            unicodeChar = '€'.code,
            unmaskedUnicodeChar = 'e'.code,
        )
        assertTrue(altGrEuro.consumed)
        assertEquals("€", altGrEuro.bytesToSend)

        val shiftTab = hw.onKeyDown(
            keyCode = KeyEvent.KEYCODE_TAB,
            metaState = KeyEvent.META_SHIFT_ON,
            unicodeChar = '\t'.code,
        )
        assertTrue(shiftTab.consumed)
        assertTrue(shiftTab.rawImmediate)
        assertEquals("\u001B[Z", shiftTab.bytesToSend)

        val esc = hw.onKeyDown(KeyEvent.KEYCODE_ESCAPE, metaState = 0, unicodeChar = 0)
        assertTrue(esc.consumed)
        assertEquals("\u001B", esc.bytesToSend)

        val appUp = hw.onKeyDown(
            keyCode = KeyEvent.KEYCODE_DPAD_UP,
            metaState = 0,
            unicodeChar = 0,
            encodeArrowKey = { dir -> "\u001BO$dir" },
        )
        assertTrue(appUp.consumed)
        assertEquals("\u001BOA", appUp.bytesToSend)

        val ctrlRight = hw.onKeyDown(
            keyCode = KeyEvent.KEYCODE_DPAD_RIGHT,
            metaState = KeyEvent.META_CTRL_ON,
            unicodeChar = 0,
            encodeArrowKey = { dir -> "\u001B[$dir" },
        )
        assertTrue(ctrlRight.consumed)
        assertTrue(ctrlRight.rawImmediate)
        assertEquals("\u001B[1;5C", ctrlRight.bytesToSend)

        val deadAccent = hw.onKeyDown(
            keyCode = KeyEvent.KEYCODE_APOSTROPHE,
            metaState = 0,
            unicodeChar = KeyCharacterMap.COMBINING_ACCENT or 0x0301,
        )
        assertTrue(deadAccent.consumed)
        assertNull(deadAccent.bytesToSend)

        val combinedE = hw.onKeyDown(KeyEvent.KEYCODE_E, metaState = 0, unicodeChar = 'e'.code)
        assertTrue(combinedE.consumed)
        assertEquals("é", combinedE.bytesToSend)
    }

    @Test
    fun `TerminalHardwareKeyController never consumes Back, system, modifier-only, or Meta keys`() {
        val hw = TerminalHardwareKeyController()

        for (keyCode in listOf(
            KeyEvent.KEYCODE_BACK,
            KeyEvent.KEYCODE_HOME,
            KeyEvent.KEYCODE_VOLUME_UP,
            KeyEvent.KEYCODE_VOLUME_DOWN,
            KeyEvent.KEYCODE_SHIFT_LEFT,
            KeyEvent.KEYCODE_CTRL_LEFT,
            KeyEvent.KEYCODE_ALT_LEFT,
            KeyEvent.KEYCODE_META_LEFT,
        )) {
            val down = hw.onKeyDown(keyCode, metaState = 0, unicodeChar = 0)
            assertFalse(down.consumed, "Expected keyCode=$keyCode to pass through")
            assertNull(down.bytesToSend)
            assertFalse(hw.onKeyUp(keyCode))
        }

        val metaK = hw.onKeyDown(
            keyCode = KeyEvent.KEYCODE_K,
            metaState = KeyEvent.META_META_ON or KeyEvent.META_META_LEFT_ON,
            unicodeChar = 'k'.code,
        )
        assertFalse(metaK.consumed)
        assertNull(metaK.bytesToSend)
    }
}
