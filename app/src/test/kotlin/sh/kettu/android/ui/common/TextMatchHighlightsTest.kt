package cn.sparkon.tutti.ui.common

import androidx.compose.ui.graphics.Color
import androidx.compose.ui.text.buildAnnotatedString
import org.junit.jupiter.api.Assertions.assertEquals
import org.junit.jupiter.api.Assertions.assertTrue
import org.junit.jupiter.api.Test
import cn.sparkon.tutti.ui.search.buildHighlightedText
import cn.sparkon.tutti.ui.session.markMatches

class TextMatchHighlightsTest {

    @Test
    fun `buildHighlightedText does not crash or drift when text contains expanding uppercase I-dot`() {
        val text = "İstanbul fix"
        val highlighted = buildHighlightedText(text, "fix", Color.Yellow)
        assertEquals(text, highlighted.text)
        assertEquals(1, highlighted.spanStyles.size)
        val span = highlighted.spanStyles.single()
        assertEquals(9, span.start)
        assertEquals(12, span.end)
        assertEquals("fix", highlighted.text.substring(span.start, span.end))
    }

    @Test
    fun `buildHighlightedText handles multiple expanding characters, matching I-dot itself, and surrogate pairs`() {
        val multi = "İİİfix bar"
        val multiHighlighted = buildHighlightedText(multi, "fix bar", Color.Yellow)
        val ranges = multiHighlighted.spanStyles.map { multi.substring(it.start, it.end) }
        assertEquals(listOf("fix", "bar"), ranges)

        val dotMatch = buildHighlightedText("İstanbul fix", "İ", Color.Yellow)
        assertTrue(dotMatch.spanStyles.isNotEmpty())
        assertEquals(0, dotMatch.spanStyles.first().start)
        assertEquals(1, dotMatch.spanStyles.first().end)

        val emojiText = "🚀 İstanbul fix"
        val emojiHighlighted = buildHighlightedText(emojiText, "fix", Color.Yellow)
        val emojiSpan = emojiHighlighted.spanStyles.single()
        assertEquals("fix", emojiText.substring(emojiSpan.start, emojiSpan.end))
    }

    @Test
    fun `markMatches handles expanding uppercase I-dot without exceeding original text bounds`() {
        val text = "İstanbul fix"
        val annotated = buildAnnotatedString {
            append(text)
            markMatches("fix", Color.Yellow)
        }
        assertEquals(1, annotated.spanStyles.size)
        val span = annotated.spanStyles.single()
        assertEquals(9, span.start)
        assertEquals(12, span.end)
        assertEquals("fix", text.substring(span.start, span.end))
    }
}
