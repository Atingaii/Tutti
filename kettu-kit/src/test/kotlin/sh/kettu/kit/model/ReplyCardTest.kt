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
}
