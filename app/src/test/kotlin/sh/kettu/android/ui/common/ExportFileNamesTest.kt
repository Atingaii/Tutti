package cn.sparkon.tutti.ui.common

import org.junit.jupiter.api.Assertions.assertEquals
import org.junit.jupiter.api.Assertions.assertFalse
import org.junit.jupiter.api.Assertions.assertTrue
import org.junit.jupiter.api.Test
import org.junit.jupiter.api.io.TempDir
import cn.sparkon.tutti.ui.artifacts.sanitizeExportFileName
import cn.sparkon.tutti.ui.bots.writeBotExportZipFile
import cn.sparkon.tutti.ui.session.SessionExportFormat
import cn.sparkon.tutti.ui.session.buildSessionExportFilename
import java.io.File

class ExportFileNamesTest {

    @Test
    fun `conversation export preserves Unicode titles instead of collapsing them to underscores`() {
        assertEquals("中文标题.md", buildSessionExportFilename("中文标题", SessionExportFormat.MARKDOWN))
        assertEquals("修复登录bug.md", buildSessionExportFilename("修复登录bug", SessionExportFormat.MARKDOWN))
        assertEquals("周会纪要 2026.md", buildSessionExportFilename("周会纪要 2026", SessionExportFormat.MARKDOWN))
        assertEquals("café notes.json", buildSessionExportFilename("café notes", SessionExportFormat.JSON))
    }

    @Test
    fun `sanitizeExportFileName handles illegal chars, dots only, Windows reserved names, and UTF-8 byte limits`() {
        assertEquals("artifact.md", sanitizeExportFileName("///:::***?\"<>|", "md"))
        assertEquals("artifact.md", sanitizeExportFileName("...", "md"))
        assertEquals("artifact.md", sanitizeExportFileName(".. . ..", "md"))
        assertEquals("artifact.md", sanitizeExportFileName(".md", "md"))

        // Windows reserved device names must be neutralized (case-insensitive, with or without dots).
        for (reserved in listOf("CON", "prn", "Aux", "NUL", "COM1", "com9", "LPT1", "lpt9", "CON.backup")) {
            val sanitized = sanitizeExportFileName(reserved, "md")
            val baseBeforeDot = sanitized.substringBefore('.').uppercase()
            assertFalse(
                baseBeforeDot in setOf("CON", "PRN", "AUX", "NUL", "COM1", "COM2", "COM3", "COM4", "COM5", "COM6", "COM7", "COM8", "COM9", "LPT1", "LPT2", "LPT3", "LPT4", "LPT5", "LPT6", "LPT7", "LPT8", "LPT9"),
                "Windows reserved name $reserved leaked as $sanitized",
            )
            assertTrue(sanitized.endsWith(".md"))
        }

        // Long multibyte Unicode titles must stay within UTF-8 byte budget including extension without broken surrogates.
        val longChinese = "中".repeat(120)
        val sanitizedZh = sanitizeExportFileName(longChinese, "md")
        assertTrue(sanitizedZh.endsWith(".md"))
        assertTrue(sanitizedZh.toByteArray(Charsets.UTF_8).size <= 255)
        assertTrue(sanitizedZh.toByteArray(Charsets.UTF_8).size <= 180)
        assertFalse(sanitizedZh.contains('\uFFFD'))

        val longEmoji = "🦊".repeat(90)
        val sanitizedEmoji = sanitizeExportFileName(longEmoji, "json")
        assertTrue(sanitizedEmoji.endsWith(".json"))
        assertTrue(sanitizedEmoji.toByteArray(Charsets.UTF_8).size <= 180)
        assertFalse(sanitizedEmoji.any { Character.isHighSurrogate(it) && sanitizedEmoji.indexOf(it) == sanitizedEmoji.lastIndex })
    }

    @Test
    fun `bot export fallback takes last segment, strips controls, forces zip suffix, and stays inside export dir`(@TempDir tempDir: File) {
        val exportDir = File(tempDir, "bot_exports")
        val payload = "PK\u0003\u0004zip".toByteArray()

        val cases = listOf(
            "../../escape.txt",
            "../../../shared_prefs/kettu.xml",
            "/abs/path/secret.db",
            "..\\..\\win-escape.zip",
            "../../",
            "bot\u0000name\n.zip",
            "my-bot",
            "   ",
            "CON.zip",
        )
        for (raw in cases) {
            val written = writeBotExportZipFile(exportDir, raw, payload)
            assertEquals(exportDir.canonicalFile, written.canonicalFile.parentFile, "Path escaped for input: $raw")
            assertTrue(written.name.endsWith(".zip", ignoreCase = true), "Missing .zip suffix for input: $raw -> ${written.name}")
            assertFalse(written.name.contains('/') || written.name.contains('\\') || written.name.any { it.code < 0x20 })
            assertEquals(payload.toList(), written.readBytes().toList())
        }

        // Ensure nothing was written outside exportDir.
        assertFalse(File(tempDir, "escape.txt").exists())
        assertFalse(File(tempDir, "shared_prefs").exists())

        // Write failure must throw rather than silently succeeding.
        val blockerFile = File(tempDir, "not-a-dir").apply { writeText("occupied") }
        var threw = false
        try {
            writeBotExportZipFile(blockerFile, "backup.zip", payload)
        } catch (_: Throwable) {
            threw = true
        }
        assertTrue(threw, "Write failure must propagate so caller surfaces an error")

        // Direct containment guard rejects traversal names.
        var rejected = false
        try {
            resolveExportFileInDir(exportDir, "../escape.zip")
        } catch (_: SecurityException) {
            rejected = true
        }
        assertTrue(rejected)
    }
}
