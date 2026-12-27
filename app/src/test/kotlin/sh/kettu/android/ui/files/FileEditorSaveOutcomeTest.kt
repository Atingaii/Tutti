package cn.sparkon.tutti.ui.files

import org.junit.jupiter.api.Assertions.assertEquals
import org.junit.jupiter.api.Assertions.assertFalse
import org.junit.jupiter.api.Assertions.assertTrue
import org.junit.jupiter.api.Test

class FileEditorSaveOutcomeTest {

    @Test
    fun `clean save closes editor and advances baseline to written snapshot`() {
        val outcome = resolveFileEditorSaveOutcome(
            savedText = "hello world",
            currentText = "hello world",
            writtenVersion = "sha256:v2",
        )

        assertEquals("hello world", outcome.baseText)
        assertEquals("sha256:v2", outcome.fileVersion)
        assertFalse(outcome.stillDirty)
        assertTrue(outcome.shouldClose)
    }

    @Test
    fun `edits typed during in-flight save keep editor dirty and open with written snapshot as baseline`() {
        val outcome = resolveFileEditorSaveOutcome(
            savedText = "hello world",
            currentText = "hello world + typed during save",
            writtenVersion = "sha256:v2",
        )

        assertEquals("hello world", outcome.baseText)
        assertEquals("sha256:v2", outcome.fileVersion)
        assertTrue(outcome.stillDirty)
        assertFalse(outcome.shouldClose)

        // A follow-up save with the updated text and no further concurrent edits settles cleanly.
        val followUp = resolveFileEditorSaveOutcome(
            savedText = "hello world + typed during save",
            currentText = "hello world + typed during save",
            writtenVersion = "sha256:v3",
        )
        assertEquals("hello world + typed during save", followUp.baseText)
        assertEquals("sha256:v3", followUp.fileVersion)
        assertFalse(followUp.stillDirty)
        assertTrue(followUp.shouldClose)
    }

    @Test
    fun `reverting concurrent edits back to saved snapshot before completion closes cleanly`() {
        val outcome = resolveFileEditorSaveOutcome(
            savedText = "line 1\nline 2",
            currentText = "line 1\nline 2",
            writtenVersion = "sha256:v4",
        )

        assertEquals("line 1\nline 2", outcome.baseText)
        assertFalse(outcome.stillDirty)
        assertTrue(outcome.shouldClose)
    }
}
