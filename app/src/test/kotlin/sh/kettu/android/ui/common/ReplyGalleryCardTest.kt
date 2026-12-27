package cn.sparkon.tutti.ui.common

import org.junit.jupiter.api.Assertions.assertEquals
import org.junit.jupiter.api.Assertions.assertFalse
import org.junit.jupiter.api.Assertions.assertTrue
import org.junit.jupiter.api.Test
import sh.kettu.kit.model.ReplyCard

class ReplyGalleryCardTest {

    @Test
    fun `parseMarkdownBlocks produces MdBlock ReplyGallery for ui gallery fences`() {
        val markdown = """
            Here are the screenshots:

            ```ui gallery
            title: Sidebar comparison
            note: Captured at 2x scale
            | File | Caption | Size |
            |---|---|---|
            | /Users/alice/.local/shots/sidebar-light.png | Light mode | 272×820 |
            | `shots/sidebar-dark.png` | Dark mode | 272×820 |
            ```

            Done.
        """.trimIndent()

        val blocks = parseMarkdownBlocks(markdown, streaming = false)
        assertEquals(3, blocks.size)
        assertTrue(blocks[0] is MdBlock.Paragraph)
        assertEquals(
            MdBlock.ReplyGallery(
                title = "Sidebar comparison",
                items = listOf(
                    ReplyCard.GalleryItem(
                        path = "/Users/alice/.local/shots/sidebar-light.png",
                        caption = "Light mode",
                        detail = "272×820",
                    ),
                    ReplyCard.GalleryItem(
                        path = "shots/sidebar-dark.png",
                        caption = "Dark mode",
                        detail = "272×820",
                    ),
                ),
                note = "Captured at 2x scale",
                done = true,
            ),
            blocks[1],
        )
        assertTrue(blocks[2] is MdBlock.Paragraph)
    }

    @Test
    fun `streaming gallery emits ReplyGallery while open and falls back when done with no items`() {
        val streamingHeaderOnly = """
            ```ui gallery
            title: Capturing screenshots
            | File | Caption |
            |---|---|
            | /Users/alice/sho
        """.trimIndent()

        val streamingBlocks = parseMarkdownBlocks(streamingHeaderOnly, streaming = true)
        assertEquals(
            listOf(
                MdBlock.ReplyGallery(
                    title = "Capturing screenshots",
                    items = emptyList(),
                    note = null,
                    done = false,
                ),
            ),
            streamingBlocks,
        )

        val finishedEmpty = """
            ```ui gallery
            title: Empty gallery
            No screenshots were captured.
            ```
        """.trimIndent()

        val fallbackBlocks = parseMarkdownBlocks(finishedEmpty, streaming = false)
        assertTrue(fallbackBlocks.none { it is MdBlock.ReplyGallery })
        assertTrue(fallbackBlocks.any { it is MdBlock.Paragraph && it.text.contains("Empty gallery") })
        assertTrue(fallbackBlocks.any { it is MdBlock.Paragraph && it.text.contains("No screenshots were captured.") })
    }

    @Test
    fun `incremental parser matches full parse chunk by chunk for ui gallery blocks`() {
        val full = """
            Intro paragraph.

            ```ui gallery
            title: Three screens
            | File | Caption | Size |
            |---|---|---|
            | shots/desktop.png | Computer | 1280 wide |
            | shots/tablet.png | Tablet | 834 wide |
            | shots/phone.png | Phone | 390 wide |
            ```

            Outro paragraph.
        """.trimIndent()

        val incremental = IncrementalMarkdownParser()
        var prefix = ""
        for (chunk in full.chunked(11)) {
            prefix += chunk
            assertEquals(
                parseMarkdownBlocks(prefix, streaming = true),
                incremental.parse(prefix, streaming = true),
                "mismatch at prefix length ${prefix.length}",
            )
        }
        assertEquals(
            parseMarkdownBlocks(full, streaming = false),
            incremental.parse(full, streaming = false),
        )
    }

    @Test
    fun `gallery layout, caption emphasis, and external URL helpers behave cleanly across sizes`() {
        // Single item always uses 1 column.
        assertEquals(1, computeGalleryGridColumns(itemCount = 1, maxWidthDp = 300f))
        assertEquals(1, computeGalleryGridColumns(itemCount = 1, maxWidthDp = 720f))

        // Phone uses horizontal strip (0 columns); tablet fills 2-3 equal columns; 4+ uses strip.
        assertEquals(0, computeGalleryGridColumns(itemCount = 2, maxWidthDp = 340f))
        assertEquals(2, computeGalleryGridColumns(itemCount = 2, maxWidthDp = 500f))
        assertEquals(0, computeGalleryGridColumns(itemCount = 3, maxWidthDp = 500f))
        assertEquals(3, computeGalleryGridColumns(itemCount = 3, maxWidthDp = 680f))
        assertEquals(0, computeGalleryGridColumns(itemCount = 4, maxWidthDp = 760f))

        // Strip tile width stays comfortable and lets the next tile peek on phones.
        val phoneTile = computeGalleryStripTileWidthDp(300f)
        assertTrue(phoneTile in 220f..240f, "phone tile width was $phoneTile")
        assertEquals(240f, computeGalleryStripTileWidthDp(360f))

        // Single image stage height bounds tall portraits (272x820) and landscape shots cleanly.
        val portraitHeight = computeSingleGalleryStageHeightDp(300f, aspectRatio = 272f / 820f)
        assertEquals(308f, portraitHeight)
        val landscapeHeight = computeSingleGalleryStageHeightDp(300f, aspectRatio = 16f / 9f)
        assertTrue(landscapeHeight in 168f..200f, "landscape height was $landscapeHeight")
        assertEquals(240f, computeSingleGalleryStageHeightDp(300f, aspectRatio = null))

        // Caption emphasis rules.
        assertTrue(shouldEmphasizeGalleryCaption("Short caption", detail = ""))
        assertTrue(shouldEmphasizeGalleryCaption("A".repeat(28), detail = ""))
        assertFalse(shouldEmphasizeGalleryCaption("A".repeat(29), detail = ""))
        assertTrue(shouldEmphasizeGalleryCaption("A very long caption that also has metadata below", detail = "272×820"))

        // External URL classification and concise label formatting.
        assertTrue(isExternalGalleryUrl("https://example.com/shots/preview.png"))
        assertTrue(isExternalGalleryUrl("http://localhost:8080/preview.png"))
        assertFalse(isExternalGalleryUrl("/Users/alice/shots/preview.png"))
        assertFalse(isExternalGalleryUrl("shots/preview.png"))
        assertFalse(isExternalGalleryUrl("file:///Users/alice/preview.png"))
        assertEquals("example.com/preview.png", formatExternalGalleryLabel("https://www.example.com/shots/preview.png"))
        assertEquals("example.com", formatExternalGalleryLabel("https://example.com/"))
    }
}
