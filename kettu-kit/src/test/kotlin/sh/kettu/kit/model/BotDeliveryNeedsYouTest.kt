package sh.kettu.kit.model

import kotlinx.serialization.Serializable
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.decodeFromJsonElement
import org.junit.jupiter.api.Assertions.assertEquals
import org.junit.jupiter.api.Test
import java.time.ZoneOffset

/**
 * Which deliveries need the user, beside the desktop's answers. `bot-delivery-needs-you.json` holds
 * made-up deliveries, each also with `passedAt`, and what desktop Kettu 0.1.104 says of each.
 */
class BotDeliveryNeedsYouTest {
    @Serializable
    private data class Case(
        val name: String,
        val passed: Boolean,
        val delivery: JsonObject,
        val desktop: Answers,
    )

    @Serializable
    private data class Answers(
        val stuck: Boolean,
        val waits: Boolean,
        val pendingDecision: Boolean,
        /** The Bot's count, which the home screen, the widgets and the notifications go by. */
        val needsYou: Int,
        val tasksNeedsYou: Int,
        val tasksDone: Int,
        val week: Int,
        val overviewReview: Boolean,
        val canDismiss: Boolean,
    )

    private val cases: List<Case> = Json.decodeFromString(
        checkNotNull(javaClass.classLoader.getResource("bot-delivery-needs-you.json")).readText(),
    )

    private fun request(delivery: BotDelivery) = BotRequest(
        id = "req-1",
        botId = "b",
        status = BotRequestStatus.Delivered,
        sessionId = "w",
        createdAt = 500.0,
        updatedAt = 3000.0,
        endedAt = 1000.0,
        delivery = delivery,
    )

    @Test
    fun `a delivery needs the user exactly when the desktop says so`() {
        for (case in cases) {
            val delivery = Json.decodeFromJsonElement<BotDelivery>(case.delivery)
            val request = request(delivery)
            val sections = BotTaskSections.build(listOf(request), nowMs = 4000.0, zoneId = ZoneOffset.UTC)
            val card = ThreadEntry.BotDelivery(
                BotDeliveryEntry(id = "d", botId = "b", requestId = request.id, delivery = delivery),
            )
            val asked = if (card.toPendingRequest() != null) 1 else 0
            val answers = Answers(
                stuck = delivery.isUnfinished,
                waits = delivery.waits,
                pendingDecision = delivery.isPendingDecision,
                needsYou = asked,
                tasksNeedsYou = sections.needsYou.size,
                tasksDone = sections.todayDone.size,
                week = sections.weekCount,
                overviewReview = selectPendingBotWorktreeDeliveries(listOf(request)).isNotEmpty(),
                canDismiss = request.canArchive,
            )
            val name = "${case.name}, passed: ${case.passed}"
            assertEquals(case.desktop, answers, name)
            assertEquals(if (case.desktop.waits) ThreadRefMark.WAITING else ThreadRefMark.DONE, requestRefMark(request), name)
        }
    }

    @Test
    fun `a card still open in the thread stops asking once its request is passed`() {
        val open = BotDelivery(summary = "Sorted", reportedAt = 1000.0)
        val card = ThreadEntry.BotDelivery(BotDeliveryEntry(id = "d", botId = "b", requestId = "req-1", delivery = open))
        assertEquals(null, card.toPendingRequest { open.copy(passedAt = 3000.0) })
    }

    @Test
    fun `a passed delivery stays listed as done, today and later`() {
        val passed = request(BotDelivery(summary = "Sorted", reportedAt = 1000.0, passedAt = 3000.0))
        val day = 24.0 * 60.0 * 60.0 * 1000.0
        val today = BotTaskSections.build(listOf(passed), nowMs = 4000.0, zoneId = ZoneOffset.UTC)
        val later = BotTaskSections.build(listOf(passed), nowMs = 4000.0 + 2 * day, zoneId = ZoneOffset.UTC)
        assertEquals(listOf(passed), today.todayDone)
        assertEquals(emptyList<BotRequest>(), today.needsYou + later.needsYou)
        assertEquals(1, later.weekCount)
        assertEquals(listOf(passed), BotRequest.groupDoneByDay(listOf(passed), ZoneOffset.UTC).flatMap { it.requests })
    }
}
