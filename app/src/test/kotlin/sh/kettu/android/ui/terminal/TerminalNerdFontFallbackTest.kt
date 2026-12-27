package cn.sparkon.tutti.ui.terminal

import org.junit.jupiter.api.Assertions.assertEquals
import org.junit.jupiter.api.Assertions.assertFalse
import org.junit.jupiter.api.Assertions.assertTrue
import org.junit.jupiter.api.Test

class TerminalNerdFontFallbackTest {

    @Test
    fun `routes Nerd Font PUA blocks including supplementary Material Design icons to fallback`() {
        val iconCodePoints = intArrayOf(
            0xE000, // Pomicons
            0xE0A0, // Powerline git branch
            0xE200, // Font Awesome Extension
            0xE300, // Weather Icons
            0xE5FA, // Seti-UI
            0xE62B, // Custom / Neovim
            0xE718, // Devicons Node.js
            0xE725, // Devicons git branch
            0xEA85, // Codicons
            0xED00, // Font Awesome
            0xF07B, // Font Awesome folder
            0xF09B, // Font Awesome GitHub
            0xF302, // Font Logos
            0xF489, // Octicons terminal
            0xF0001, // Material Design Icons start (surrogate pair)
            0xF024B, // Material Design folder (surrogate pair)
            0xF1AF0, // Material Design Icons end (surrogate pair)
        )

        var probeCount = 0
        for (cp in iconCodePoints) {
            val text = String(Character.toChars(cp))
            assertTrue(TerminalNerdFontFallback.isNerdFontPuaCodePoint(cp), "Expected PUA Nerd Font for U+${cp.toString(16)}")
            assertFalse(TerminalNerdFontFallback.isPowerlineSeparatorCodePoint(cp))
            assertEquals(
                TerminalGlyphFont.NERD_FONT_ICON,
                TerminalNerdFontFallback.resolveGlyphFont(
                    text = text,
                    hasNerdFont = true,
                    primaryHasCustomTypeface = false,
                    primaryHasGlyph = {
                        probeCount++
                        false
                    },
                ),
                "Expected NERD_FONT_ICON for U+${cp.toString(16)}",
            )
        }
        // Bundled JetBrains Mono has no PUA icons, so default font skips probing.
        assertEquals(0, probeCount)
    }

    @Test
    fun `routes Powerline divider glyphs to full-cell Powerline rendering`() {
        val powerlineDividers = intArrayOf(
            0xE0B0, // Right solid arrow
            0xE0B1, // Right thin arrow
            0xE0B2, // Left solid arrow
            0xE0B3, // Left thin arrow
            0xE0B4, // Right semicircle
            0xE0B6, // Left semicircle
            0xE0BC, // Upper left triangle
            0xE0C8, // Pixelated squares
            0xE0D7, // Inverted right divider
        )
        for (cp in powerlineDividers) {
            val text = String(Character.toChars(cp))
            assertTrue(TerminalNerdFontFallback.isPowerlineSeparatorCodePoint(cp))
            assertEquals(
                TerminalGlyphFont.NERD_FONT_POWERLINE,
                TerminalNerdFontFallback.resolveGlyphFont(
                    text = text,
                    hasNerdFont = true,
                    primaryHasCustomTypeface = false,
                    primaryHasGlyph = { false },
                ),
            )
        }
    }

    @Test
    fun `keeps ASCII, CJK, box drawing, and Emoji on primary font`() {
        val primarySamples = listOf(
            "A",
            "M",
            "中",
            "─",
            "█",
            "\u2665", // Black heart suit
            "\u26A1", // High voltage emoji
            String(Character.toChars(0x1F680)), // Rocket emoji
            "\uE0B0\uE0B0", // Multi-codepoint string
            "",
        )
        for (sample in primarySamples) {
            assertEquals(
                TerminalGlyphFont.PRIMARY,
                TerminalNerdFontFallback.resolveGlyphFont(
                    text = sample,
                    hasNerdFont = true,
                    primaryHasCustomTypeface = false,
                    primaryHasGlyph = { false },
                ),
                "Expected PRIMARY for '$sample'",
            )
        }
    }

    @Test
    fun `respects custom theme font glyphs when present and falls back when missing`() {
        val branch = "\uE0A0"
        val arrow = "\uE0B0"

        assertEquals(
            TerminalGlyphFont.PRIMARY,
            TerminalNerdFontFallback.resolveGlyphFont(
                text = branch,
                hasNerdFont = true,
                primaryHasCustomTypeface = true,
                primaryHasGlyph = { true },
            ),
        )
        assertEquals(
            TerminalGlyphFont.NERD_FONT_ICON,
            TerminalNerdFontFallback.resolveGlyphFont(
                text = branch,
                hasNerdFont = true,
                primaryHasCustomTypeface = true,
                primaryHasGlyph = { false },
            ),
        )
        assertEquals(
            TerminalGlyphFont.NERD_FONT_POWERLINE,
            TerminalNerdFontFallback.resolveGlyphFont(
                text = arrow,
                hasNerdFont = true,
                primaryHasCustomTypeface = true,
                primaryHasGlyph = { false },
            ),
        )
    }

    @Test
    fun `uses supplemental Nerd Font symbols only when primary font lacks glyph`() {
        for (cp in intArrayOf(0x23FB, 0x23FE, 0x2B58, 0x276F)) {
            val text = String(Character.toChars(cp))
            assertTrue(TerminalNerdFontFallback.isNerdFontSupplementalSymbol(cp))
            assertEquals(
                TerminalGlyphFont.PRIMARY,
                TerminalNerdFontFallback.resolveGlyphFont(
                    text = text,
                    hasNerdFont = true,
                    primaryHasCustomTypeface = false,
                    primaryHasGlyph = { true },
                ),
            )
            assertEquals(
                TerminalGlyphFont.NERD_FONT_ICON,
                TerminalNerdFontFallback.resolveGlyphFont(
                    text = text,
                    hasNerdFont = true,
                    primaryHasCustomTypeface = false,
                    primaryHasGlyph = { false },
                ),
            )
        }
    }

    @Test
    fun `handles text variation selector and degrades gracefully when Nerd Font is unavailable`() {
        val folderWithVs15 = "\uF07B\uFE0E"
        assertEquals(
            TerminalGlyphFont.NERD_FONT_ICON,
            TerminalNerdFontFallback.resolveGlyphFont(
                text = folderWithVs15,
                hasNerdFont = true,
                primaryHasCustomTypeface = false,
                primaryHasGlyph = { false },
            ),
        )
        assertEquals(
            TerminalGlyphFont.PRIMARY,
            TerminalNerdFontFallback.resolveGlyphFont(
                text = "\uF07B",
                hasNerdFont = false,
                primaryHasCustomTypeface = false,
                primaryHasGlyph = { false },
            ),
        )
    }
}
