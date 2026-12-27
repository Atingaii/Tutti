package cn.sparkon.tutti.ui.files

import androidx.compose.ui.text.TextRange
import androidx.compose.ui.text.input.TextFieldValue
import org.junit.jupiter.api.Assertions.assertEquals
import org.junit.jupiter.api.Assertions.assertFalse
import org.junit.jupiter.api.Assertions.assertNull
import org.junit.jupiter.api.Assertions.assertTrue
import org.junit.jupiter.api.Test

class FileEditorHistoryTest {

    @Test
    fun `small files keep up to maxEntries snapshots`() {
        val history = FileEditorHistory()
        for (i in 0 until 120) {
            history.push(TextFieldValue("line-$i", TextRange(0)))
        }

        assertEquals(FILE_EDITOR_MAX_HISTORY_ENTRIES, history.undoCount)
        assertTrue(history.canUndo)
        assertFalse(history.canRedo)

        val latest = history.undo(TextFieldValue("current", TextRange(0)))
        assertEquals("line-119", latest?.text)
        assertTrue(history.canRedo)
    }

    @Test
    fun `large files are capped by total byte budget instead of keeping 100 full copies`() {
        val history = FileEditorHistory(
            maxEntries = 100,
            maxBytes = 16L * 1024L * 1024L,
            minRecentSteps = 3,
        )
        // Each 1 MiB snapshot occupies 2 MiB in UTF-16 budget -> cap holds 8 snapshots.
        val base = "a".repeat(1024 * 1024 - 4)
        for (i in 0 until 25) {
            history.push(TextFieldValue("$base${i.toString().padStart(4, '0')}", TextRange(0)))
        }

        assertEquals(8, history.undoCount)
        assertTrue(history.totalBytes <= 16L * 1024L * 1024L)

        // Most recent snapshots are retained in LIFO order.
        val popped = history.undo(TextFieldValue("${base}9999", TextRange(0)))
        assertEquals("${base}0024", popped?.text)
        assertTrue(history.totalBytes <= 16L * 1024L * 1024L)
    }

    @Test
    fun `very large files always keep the most recent steps and support undo-redo round-trip`() {
        val history = FileEditorHistory(
            maxEntries = 100,
            maxBytes = 1_000L,
            minRecentSteps = 3,
        )
        // Each snapshot is 1,000 chars = 2,000 bytes (> maxBytes), yet minRecentSteps stays available.
        val prefix = "x".repeat(999)
        for (i in 0 until 6) {
            history.push(TextFieldValue("$prefix$i", TextRange(0)))
        }

        assertEquals(3, history.undoCount)
        var current = TextFieldValue("${prefix}6", TextRange(0))
        val undone = mutableListOf<String>()
        while (history.canUndo) {
            current = history.undo(current)!!
            undone += current.text.last().toString()
        }
        assertEquals(listOf("5", "4", "3"), undone)
        assertNull(history.undo(current))

        val redone = mutableListOf<String>()
        while (history.canRedo) {
            current = history.redo(current)!!
            redone += current.text.last().toString()
        }
        assertEquals(listOf("4", "5", "6"), redone)
    }

    @Test
    fun `utf8ByteLength matches UTF-8 encoding without allocating a byte array`() {
        val samples = listOf(
            "",
            "hello world",
            "café naïve",
            "中文和ASCII混合 123",
            "emoji \uD83D\uDE00\uD83C\uDF89 end",
            "lone high \uD83D and low \uDE00 surrogates",
        )
        for (sample in samples) {
            assertEquals(sample.toByteArray(Charsets.UTF_8).size, utf8ByteLength(sample), sample)
        }
    }
}
