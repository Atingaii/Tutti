package cn.sparkon.tutti.ui.terminal

import org.junit.jupiter.api.Assertions.assertEquals
import org.junit.jupiter.api.Test

class TerminalStickyModifiersTest {

    @Test
    fun `no modifiers leaves input unchanged`() {
        assertEquals("", applyStickyModifiers("", ctrl = false, alt = false, shift = false))
        assertEquals("abc", applyStickyModifiers("abc", ctrl = false, alt = false, shift = false))
        assertEquals("\u001B[A", applyStickyModifiers("\u001B[A", ctrl = false, alt = false, shift = false))
    }

    @Test
    fun `ctrl modifier encodes C0 control bytes including Ctrl+C and Ctrl+Space and Ctrl+Question`() {
        assertEquals("\u0003", TERMINAL_CTRL_C)
        assertEquals("\u0003", applyStickyModifiers("c", ctrl = true, alt = false, shift = false))
        assertEquals("\u0003", applyStickyModifiers("C", ctrl = true, alt = false, shift = false))
        assertEquals("\u0004", applyStickyModifiers("d", ctrl = true, alt = false, shift = false))
        assertEquals("\u001A", applyStickyModifiers("z", ctrl = true, alt = false, shift = false))
        assertEquals("\u0000", applyStickyModifiers(" ", ctrl = true, alt = false, shift = false))
        assertEquals("\u007F", applyStickyModifiers("?", ctrl = true, alt = false, shift = false))
        assertEquals("\u001B", applyStickyModifiers("[", ctrl = true, alt = false, shift = false))
        assertEquals("\u001F", applyStickyModifiers("_", ctrl = true, alt = false, shift = false))
    }

    @Test
    fun `alt modifier prefixes ESC to characters and preserves trailing characters`() {
        assertEquals("\u001Bb", applyStickyModifiers("b", ctrl = false, alt = true, shift = false))
        assertEquals("\u001Bf", applyStickyModifiers("f", ctrl = false, alt = true, shift = false))
        assertEquals("\u001Babc", applyStickyModifiers("abc", ctrl = false, alt = true, shift = false))
    }

    @Test
    fun `shift modifier uppercases letters and shifts US punctuation for first character`() {
        assertEquals("A", applyStickyModifiers("a", ctrl = false, alt = false, shift = true))
        assertEquals("Z", applyStickyModifiers("z", ctrl = false, alt = false, shift = true))
        assertEquals("Abc", applyStickyModifiers("abc", ctrl = false, alt = false, shift = true))
        assertEquals("!", applyStickyModifiers("1", ctrl = false, alt = false, shift = true))
        assertEquals("@", applyStickyModifiers("2", ctrl = false, alt = false, shift = true))
        assertEquals("_", applyStickyModifiers("-", ctrl = false, alt = false, shift = true))
        assertEquals("+", applyStickyModifiers("=", ctrl = false, alt = false, shift = true))
        assertEquals("?", applyStickyModifiers("/", ctrl = false, alt = false, shift = true))
        assertEquals("~", applyStickyModifiers("`", ctrl = false, alt = false, shift = true))
        assertEquals("|", applyStickyModifiers("\\", ctrl = false, alt = false, shift = true))
        assertEquals("A", applyStickyModifiers("A", ctrl = false, alt = false, shift = true))
    }

    @Test
    fun `modifier combinations compose Shift, Ctrl, and Alt cleanly`() {
        // Alt + Shift + letter
        assertEquals("\u001BA", applyStickyModifiers("a", ctrl = false, alt = true, shift = true))
        assertEquals("\u001B?", applyStickyModifiers("/", ctrl = false, alt = true, shift = true))

        // Ctrl + Alt + letter
        assertEquals("\u001B\u0003", applyStickyModifiers("c", ctrl = true, alt = true, shift = false))

        // Ctrl + Shift + letter / shifted symbol
        assertEquals("\u0003", applyStickyModifiers("c", ctrl = true, alt = false, shift = true))
        assertEquals("\u001F", applyStickyModifiers("-", ctrl = true, alt = false, shift = true))
        assertEquals("\u007F", applyStickyModifiers("/", ctrl = true, alt = false, shift = true))
        assertEquals("\u0000", applyStickyModifiers("2", ctrl = true, alt = false, shift = true))

        // Ctrl + Alt + Shift
        assertEquals("\u001B\u0003", applyStickyModifiers("c", ctrl = true, alt = true, shift = true))
    }

    @Test
    fun `special keys encode Shift+Tab backtab and xterm modified arrow keys`() {
        // Shift + Tab -> ANSI backtab
        assertEquals("\u001B[Z", applyStickyModifiers("\t", ctrl = false, alt = false, shift = true))
        assertEquals("\u001B\u001B[Z", applyStickyModifiers("\t", ctrl = false, alt = true, shift = true))
        assertEquals("\u001B\t", applyStickyModifiers("\t", ctrl = false, alt = true, shift = false))

        // Arrow keys (both CSI and SS3 modes)
        assertEquals("\u001B[1;2A", applyStickyModifiers("\u001B[A", ctrl = false, alt = false, shift = true))
        assertEquals("\u001B[1;2B", applyStickyModifiers("\u001BOB", ctrl = false, alt = false, shift = true))
        assertEquals("\u001B[1;3C", applyStickyModifiers("\u001B[C", ctrl = false, alt = true, shift = false))
        assertEquals("\u001B[1;4D", applyStickyModifiers("\u001B[D", ctrl = false, alt = true, shift = true))
        assertEquals("\u001B[1;5A", applyStickyModifiers("\u001B[A", ctrl = true, alt = false, shift = false))
        assertEquals("\u001B[1;6C", applyStickyModifiers("\u001BOC", ctrl = true, alt = false, shift = true))
        assertEquals("\u001B[1;7D", applyStickyModifiers("\u001B[D", ctrl = true, alt = true, shift = false))
        assertEquals("\u001B[1;8B", applyStickyModifiers("\u001B[B", ctrl = true, alt = true, shift = true))

        // Standalone C0 control bytes (e.g. ^C \u0003, ESC, Enter) are never mangled
        assertEquals("\u0003", applyStickyModifiers(TERMINAL_CTRL_C, ctrl = true, alt = false, shift = true))
        assertEquals("\u001B\u0003", applyStickyModifiers(TERMINAL_CTRL_C, ctrl = false, alt = true, shift = false))
        assertEquals("\u001B", applyStickyModifiers("\u001B", ctrl = true, alt = false, shift = true))
        assertEquals("\r", applyStickyModifiers("\r", ctrl = false, alt = false, shift = true))
        assertEquals("\u001B\r", applyStickyModifiers("\r", ctrl = false, alt = true, shift = false))
    }
}
