package sh.kettu.kit.highlight

import org.junit.jupiter.api.Assertions.assertEquals
import org.junit.jupiter.api.Assertions.assertNull
import org.junit.jupiter.api.Assertions.assertTrue
import org.junit.jupiter.api.Test

class CodeHighlighterTest {

    @Test
    fun `fromPath maps ets and d_ets files to TypeScript and ignores dotfiles`() {
        assertEquals(CodeLanguage.TYPESCRIPT, CodeLanguage.fromPath("entry/src/main/ets/pages/Index.ets"))
        assertEquals(CodeLanguage.TYPESCRIPT, CodeLanguage.fromPath("entry/src/main/ets/types/api.d.ets"))
        assertEquals(CodeLanguage.TYPESCRIPT, CodeLanguage.fromPath("entry\\src\\main\\ets\\pages\\INDEX.ETS"))
        assertEquals(CodeLanguage.TYPESCRIPT, CodeLanguage.fromPath("entry\\src\\main\\ets\\types\\API.D.ETS"))
        assertEquals(CodeLanguage.BASH, CodeLanguage.fromPath(".bashrc"))
        assertNull(CodeLanguage.fromPath(".ets"))
        assertNull(CodeLanguage.fromPath("ets"))
        assertNull(CodeLanguage.fromPath("Index.ets.bak"))
        assertNull(CodeLanguage.fromPath("Index.arkts"))
    }

    @Test
    fun `fromName maps ets, dot-ets, and arkts fence labels to TypeScript`() {
        assertEquals(CodeLanguage.TYPESCRIPT, CodeLanguage.fromName("ets"))
        assertEquals(CodeLanguage.TYPESCRIPT, CodeLanguage.fromName("ETS"))
        assertEquals(CodeLanguage.TYPESCRIPT, CodeLanguage.fromName(".ets"))
        assertEquals(CodeLanguage.TYPESCRIPT, CodeLanguage.fromName("arkts"))
        assertEquals(CodeLanguage.TYPESCRIPT, CodeLanguage.fromName("ArkTS"))
        assertEquals(CodeLanguage.TYPESCRIPT, CodeLanguage.fromName("  arkts  "))
        assertEquals(CodeLanguage.TYPESCRIPT, CodeLanguage.fromName("mts"))
        assertEquals(CodeLanguage.TYPESCRIPT, CodeLanguage.fromName("cts"))
        assertNull(CodeLanguage.fromName(".arkts"))
    }

    @Test
    fun `highlight tokenizes ArkTS decorators, keywords, types, strings, and numbers`() {
        val code = """
            @Entry
            @Component
            struct Index {
              @State private title: string = 'Kettu'
              private count: number = 42
            }
        """.trimIndent()
        val byPath = CodeHighlighter.highlight(code, "entry/src/main/ets/pages/Index.ets")
        val byFence = CodeHighlighter.highlight(code, "arkts")

        assertEquals(byPath, byFence)
        assertTrue(byPath.any { it.type == HighlightTokenType.ATTR && code.substring(it.start, it.end) == "@Component" })
        assertTrue(byPath.any { it.type == HighlightTokenType.KEYWORD && code.substring(it.start, it.end) == "private" })
        assertTrue(byPath.any { it.type == HighlightTokenType.TYPE && code.substring(it.start, it.end) == "number" })
        assertTrue(byPath.any { it.type == HighlightTokenType.STRING && code.substring(it.start, it.end) == "'Kettu'" })
        assertTrue(byPath.any { it.type == HighlightTokenType.NUMBER && code.substring(it.start, it.end) == "42" })
    }
}
