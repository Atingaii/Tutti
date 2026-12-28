package sh.kettu.kit.model

import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.boolean
import kotlinx.serialization.json.jsonArray
import kotlinx.serialization.json.jsonObject
import kotlinx.serialization.json.jsonPrimitive
import org.junit.jupiter.api.Assertions.assertEquals
import org.junit.jupiter.api.Test

/**
 * What the desktop makes of every sample card, whole and while it is written, and of whole replies
 * with cards in them.
 */
class ReplyCardTest {
    @Test
    fun numericGalleryPaths() {
        val source = "| File | Caption |\n|---|---|\n| 1.png | First |\n| 2.png | Second |\n"
        for (done in listOf(false, true)) {
            val card = ReplyCard.parse("gallery", if (done) source else source + "| 3.p", done)
            assertEquals(listOf("1.png", "2.png"), card.galleryItems().map { it.path })
        }
    }

    private val samples = Json.parseToJsonElement(
        checkNotNull(javaClass.classLoader.getResource("reply-cards.json")).readText(),
    ).jsonObject

    private fun JsonObject.text(key: String) = getValue(key).jsonPrimitive.content

    @Test
    fun `reads each card as the desktop does, whole and while it is written`() {
        val cards = samples.getValue("cards").jsonArray.map { it.jsonObject }
        assertEquals(210, cards.size)
        for (card in cards) {
            val done = card.getValue("done").jsonPrimitive.boolean
            val read = ReplyCard.parse(ReplyCard.nameOf(card.text("name")), card.text("source"), done)
            assertEquals(card.text("plain"), read.markdown(), "${card.text("name")}, done $done: ${card.text("source")}")
        }
    }

    @Test
    fun `takes the cards out of a reply and leaves other fences alone`() {
        for (reply in samples.getValue("replies").jsonArray.map { it.jsonObject }) {
            assertEquals(reply.text("plain"), ReplyCard.plain(reply.text("markdown")))
        }
    }

    @Test
    fun `galleryItems extracts paths, captions, and joined details only for gallery cards`() {
        val card = ReplyCard.parse(
            name = "gallery",
            source = """
                title: Before and after
                note: Captured on light and dark themes
                | File | Caption | Size | Theme |
                |---|---|---|---|
                | /Users/alice/.local/shots/sidebar-light.png | Sidebar light | 272×820 | Light |
                | `shots/home-desktop.png` | Computer | 1280 wide | |
                | ![After](</Users/alice/My Shots/after (1).png> "After") | After spacing fix | | Dark |
                | [Mobile shot](shots/mobile.webp) | Mobile | 390 wide | |
                | [External](https://example.com/preview.png) | Hosted preview | | |
                |   | Blank path skipped | 100 | |
                | `` | Backtick-only skipped | | |
                | ![]() | Empty image skipped | | |
            """.trimIndent(),
            done = true,
        )

        assertEquals("Before and after", card.title)
        assertEquals("Captured on light and dark themes", card.note)
        assertEquals(true, card.done)
        assertEquals(
            listOf(
                ReplyCard.GalleryItem(
                    path = "/Users/alice/.local/shots/sidebar-light.png",
                    caption = "Sidebar light",
                    detail = "272×820 · Light",
                ),
                ReplyCard.GalleryItem(
                    path = "shots/home-desktop.png",
                    caption = "Computer",
                    detail = "1280 wide",
                ),
                ReplyCard.GalleryItem(
                    path = "/Users/alice/My Shots/after (1).png",
                    caption = "After spacing fix",
                    detail = "Dark",
                ),
                ReplyCard.GalleryItem(
                    path = "shots/mobile.webp",
                    caption = "Mobile",
                    detail = "390 wide",
                ),
                ReplyCard.GalleryItem(
                    path = "https://example.com/preview.png",
                    caption = "Hosted preview",
                    detail = "",
                ),
            ),
            card.galleryItems(),
        )

        // Non-gallery cards never produce gallery items even if their rows contain image paths.
        val filesCard = ReplyCard.parse(
            name = "files",
            source = """
                | Path | Note |
                |---|---|
                | shots/home-desktop.png | Updated |
            """.trimIndent(),
            done = true,
        )
        assertEquals(emptyList<ReplyCard.GalleryItem>(), filesCard.galleryItems())
    }

    @Test
    fun `galleryItemsInMarkdown collects top-level galleries and skips nested code fences`() {
        val markdown = """
            Here are the screenshots:

            ```ui gallery
            title: First set
            | File | Caption |
            |---|---|
            | /Users/alice/shots/a.png | First |
            | `shots/b.png` | Second |
            ```

            ````markdown
            ```ui gallery
            | File | Caption |
            |---|---|
            | /Users/alice/shots/nested.png | Should not be extracted |
            ```
            ````

            ~~~ui gallery
            | File | Caption |
            |---|---|
            | ![Third](</Users/alice/My Shots/c.png>) | Third |
            ~~~
        """.trimIndent()

        assertEquals(
            listOf(
                ReplyCard.GalleryItem("/Users/alice/shots/a.png", "First", ""),
                ReplyCard.GalleryItem("shots/b.png", "Second", ""),
                ReplyCard.GalleryItem("/Users/alice/My Shots/c.png", "Third", ""),
            ),
            ReplyCard.galleryItemsInMarkdown(markdown),
        )
    }

    @Test
    fun `galleryItems respects streaming partial rows when done is false`() {
        val partial = ReplyCard.parse(
            name = "gallery",
            source = """
                title: Streaming
                | File | Caption |
                |---|---|
                | shots/first.png | Ready |
                | shots/sec
            """.trimIndent(),
            done = false,
        )
        assertEquals(false, partial.done)
        assertEquals(
            listOf(ReplyCard.GalleryItem("shots/first.png", "Ready", "")),
            partial.galleryItems(),
        )
    }
}
