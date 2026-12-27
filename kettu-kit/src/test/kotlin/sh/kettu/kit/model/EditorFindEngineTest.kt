package sh.kettu.kit.model

import org.junit.jupiter.api.Assertions.assertEquals
import org.junit.jupiter.api.Assertions.assertTrue
import org.junit.jupiter.api.Test

class EditorFindEngineTest {

    @Test
    fun `whole word find matches non-ASCII Latin words and respects word boundaries`() {
        val text = "café open CAFÉ cafébar foo_café foo(café)"
        val matches = EditorFindEngine.findAll(
            text = text,
            query = "café",
            options = EditorFindOptions(matchCase = false, wholeWord = true),
        ).getOrThrow()

        assertEquals(
            listOf("café", "CAFÉ", "café"),
            matches.map { text.substring(it.start, it.end) },
        )
        assertEquals(listOf(0 to 4, 10 to 14, 36 to 40), matches.map { it.start to it.end })

        val caseSensitive = EditorFindEngine.findAll(
            text = text,
            query = "café",
            options = EditorFindOptions(matchCase = true, wholeWord = true),
        ).getOrThrow()
        assertEquals(listOf(0 to 4, 36 to 40), caseSensitive.map { it.start to it.end })
    }

    @Test
    fun `whole word find matches CJK words by desktop CodeMirror word boundaries`() {
        // CJK ideographs are word characters: surrounded by spaces or punctuation matches,
        // while adjacent ideographs, digits, or underscore do not form a boundary.
        val spaced = "中文 搜索 「中文」测试 中文搜索 中文123 中文_test"
        val matches = EditorFindEngine.findAll(
            text = spaced,
            query = "中文",
            options = EditorFindOptions(wholeWord = true),
        ).getOrThrow()

        assertEquals(listOf(0 to 2, 7 to 9), matches.map { it.start to it.end })
    }

    @Test
    fun `whole word find handles combining marks, punctuation queries, and regex mode`() {
        val combining = "cafe\u0301 open"
        val combinedMatch = EditorFindEngine.findAll(
            text = combining,
            query = "cafe\u0301",
            options = EditorFindOptions(wholeWord = true),
        ).getOrThrow()
        assertEquals(listOf(0 to 5), combinedMatch.map { it.start to it.end })

        // Base prefix must not split a combining mark sequence.
        val splitCombined = EditorFindEngine.findAll(
            text = combining,
            query = "cafe",
            options = EditorFindOptions(wholeWord = true),
        ).getOrThrow()
        assertTrue(splitCombined.isEmpty())

        val punct = "foo(bar)"
        val punctMatch = EditorFindEngine.findAll(
            text = punct,
            query = "(bar)",
            options = EditorFindOptions(wholeWord = true),
        ).getOrThrow()
        assertEquals(listOf(3 to 8), punctMatch.map { it.start to it.end })

        val regexMatch = EditorFindEngine.findAll(
            text = "café open cafébar",
            query = "caf.",
            options = EditorFindOptions(wholeWord = true, regex = true),
        ).getOrThrow()
        assertEquals(listOf(0 to 4), regexMatch.map { it.start to it.end })

        // Supplementary-plane ideograph (surrogate pair U+20BB7).
        val suppText = "\uD842\uDFB7 open \uD842\uDFB7x"
        val suppMatch = EditorFindEngine.findAll(
            text = suppText,
            query = "\uD842\uDFB7",
            options = EditorFindOptions(wholeWord = true),
        ).getOrThrow()
        assertEquals(listOf(0 to 2), suppMatch.map { it.start to it.end })

        val afterSupp = EditorFindEngine.findAll(
            text = "\uD842\uDFB7x x",
            query = "x",
            options = EditorFindOptions(wholeWord = true),
        ).getOrThrow()
        assertEquals(listOf(4 to 5), afterSupp.map { it.start to it.end })
    }
}
