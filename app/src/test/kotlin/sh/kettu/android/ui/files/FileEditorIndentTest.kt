package cn.sparkon.tutti.ui.files

import androidx.compose.ui.text.TextRange
import androidx.compose.ui.text.input.TextFieldValue
import org.junit.jupiter.api.Assertions.assertEquals
import org.junit.jupiter.api.Test

class FileEditorIndentTest {

    @Test
    fun `indent at start of leading empty line does not crash and indents first line`() {
        val result = adjustFileEditorIndent(
            value = TextFieldValue("\nabc", TextRange(0)),
            outdent = false,
        )

        assertEquals("  \nabc", result.text)
        assertEquals(TextRange(2), result.selection)
    }

    @Test
    fun `outdent at start of leading empty line does not crash and leaves buffer unchanged`() {
        val result = adjustFileEditorIndent(
            value = TextFieldValue("\nabc", TextRange(0)),
            outdent = true,
        )

        assertEquals("\nabc", result.text)
        assertEquals(TextRange(0), result.selection)
    }

    @Test
    fun `multi-line selection starting at offset 0 on leading empty line includes first line`() {
        val indented = adjustFileEditorIndent(
            value = TextFieldValue("\nabc", TextRange(0, 2)),
            outdent = false,
        )

        assertEquals("  \n  abc", indented.text)
        assertEquals(TextRange(2, 6), indented.selection)

        val outdented = adjustFileEditorIndent(
            value = TextFieldValue("  \n  abc", TextRange(0, 6)),
            outdent = true,
        )

        assertEquals("\nabc", outdented.text)
        assertEquals(TextRange(0, 2), outdented.selection)
    }

    @Test
    fun `selection ending immediately after newline only adjusts lines before that newline`() {
        val leadingEmptyOnly = adjustFileEditorIndent(
            value = TextFieldValue("\nabc", TextRange(0, 1)),
            outdent = false,
        )
        assertEquals("  \nabc", leadingEmptyOnly.text)
        assertEquals(TextRange(2, 3), leadingEmptyOnly.selection)

        val firstLineOnly = adjustFileEditorIndent(
            value = TextFieldValue("abc\ndef", TextRange(0, 4)),
            outdent = false,
        )
        assertEquals("  abc\ndef", firstLineOnly.text)
        assertEquals(TextRange(2, 6), firstLineOnly.selection)

        val outdentFirstLineOnly = adjustFileEditorIndent(
            value = TextFieldValue("  abc\n  def", TextRange(0, 6)),
            outdent = true,
        )
        assertEquals("abc\n  def", outdentFirstLineOnly.text)
        assertEquals(TextRange(0, 4), outdentFirstLineOnly.selection)
    }

    @Test
    fun `empty text and single newline handle indent and outdent safely`() {
        assertEquals(
            TextFieldValue("  ", TextRange(2)),
            adjustFileEditorIndent(TextFieldValue("", TextRange(0)), outdent = false),
        )
        assertEquals(
            TextFieldValue("", TextRange(0)),
            adjustFileEditorIndent(TextFieldValue("", TextRange(0)), outdent = true),
        )
        assertEquals(
            TextFieldValue("  \n", TextRange(2)),
            adjustFileEditorIndent(TextFieldValue("\n", TextRange(0)), outdent = false),
        )
        assertEquals(
            TextFieldValue("\n", TextRange(0)),
            adjustFileEditorIndent(TextFieldValue("\n", TextRange(0)), outdent = true),
        )
        assertEquals(
            TextFieldValue("\n  ", TextRange(3)),
            adjustFileEditorIndent(TextFieldValue("\n", TextRange(1)), outdent = false),
        )
    }

    @Test
    fun `crlf leading empty line and multi-line indent preserve crlf endings`() {
        val indentedFirst = adjustFileEditorIndent(
            value = TextFieldValue("\r\nabc", TextRange(0)),
            outdent = false,
        )
        assertEquals("  \r\nabc", indentedFirst.text)
        assertEquals(TextRange(2), indentedFirst.selection)

        val indentedBoth = adjustFileEditorIndent(
            value = TextFieldValue("\r\nabc", TextRange(0, 3)),
            outdent = false,
        )
        assertEquals("  \r\n  abc", indentedBoth.text)
        assertEquals(TextRange(2, 7), indentedBoth.selection)

        val outdentedBoth = adjustFileEditorIndent(
            value = indentedBoth,
            outdent = true,
        )
        assertEquals("\r\nabc", outdentedBoth.text)
        assertEquals(TextRange(0, 3), outdentedBoth.selection)
    }

    @Test
    fun `normal multi-line indent and outdent handle tabs spaces reversed selection and clamping`() {
        val indented = adjustFileEditorIndent(
            value = TextFieldValue("one\ntwo\nthree", TextRange(1, 9)),
            outdent = false,
        )
        assertEquals("  one\n  two\n  three", indented.text)
        assertEquals(TextRange(3, 15), indented.selection)

        val outdentedMixed = adjustFileEditorIndent(
            value = TextFieldValue("\tone\n  two\n three\nfour", TextRange(1, 19)),
            outdent = true,
        )
        assertEquals("one\ntwo\nthree\nfour", outdentedMixed.text)
        assertEquals(TextRange(0, 15), outdentedMixed.selection)

        // Selection ending inside removed leading spaces on the last line clamps to that line's start.
        val clampedEnd = adjustFileEditorIndent(
            value = TextFieldValue("abc\n  def", TextRange(3, 5)),
            outdent = true,
        )
        assertEquals("abc\ndef", clampedEnd.text)
        assertEquals(TextRange(3, 4), clampedEnd.selection)

        // Reversed selection direction is preserved.
        val reversed = adjustFileEditorIndent(
            value = TextFieldValue("\nabc", TextRange(2, 0)),
            outdent = false,
        )
        assertEquals("  \n  abc", reversed.text)
        assertEquals(TextRange(6, 2), reversed.selection)
    }
}
