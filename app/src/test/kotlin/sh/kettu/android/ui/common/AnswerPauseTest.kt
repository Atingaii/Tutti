package cn.sparkon.tutti.ui.common

import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.cancel
import kotlinx.serialization.json.JsonNull
import org.junit.jupiter.api.AfterEach
import org.junit.jupiter.api.Assertions.assertEquals
import org.junit.jupiter.api.Assertions.assertFalse
import org.junit.jupiter.api.Assertions.assertTrue
import org.junit.jupiter.api.Test
import cn.sparkon.tutti.app.RequestAnswerer
import cn.sparkon.tutti.app.answerKey
import cn.sparkon.tutti.ui.session.answerableCards
import sh.kettu.kit.client.FixtureChannel
import sh.kettu.kit.client.HostClient
import sh.kettu.kit.model.PendingPermission
import sh.kettu.kit.model.PermissionKind
import sh.kettu.kit.model.ThreadRequest
import sh.kettu.kit.model.ToolEntry

/** Answers that have only just come up wait before taking a tap or key press. */
class AnswerPauseTest {

    private var time = 1_000L
    private val pause = AnswerPause { time }
    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.Unconfined)
    private var sent = 0
    private val answerer = RequestAnswerer(
        client = HostClient(
            FixtureChannel().handle("permissions.respond") {
                sent += 1
                JsonNull
            },
        ),
        scope = scope,
        mayAllow = { true },
        computerName = { "Studio" },
    )

    private val a = permission("a")
    private val b = permission("b")
    private val c = permission("c")

    @AfterEach
    fun stop() = scope.cancel()

    private fun permission(id: String): ThreadRequest.Permission {
        val pending = PendingPermission(
            requestId = id,
            options = listOf(PendingPermission.Option(id = "allow", name = "Allow", kind = PermissionKind.ALLOW_ONCE)),
        )
        return ThreadRequest.Permission(ToolEntry(id = "tool-$id", title = "Run", permission = pending), pending)
    }

    private fun show(
        request: ThreadRequest,
        vararg waiting: ThreadRequest,
        mayFollowAnswer: Boolean = true,
    ) = pause.show(
        AnswerableItem(request.answerKey, mayFollowAnswer = mayFollowAnswer) {
            answerer.answeredHere("s", request)
        },
        waiting.map { it.answerKey },
    )

    private fun openSettled(request: ThreadRequest, vararg waiting: ThreadRequest) {
        show(request, *waiting)
        time += ANSWER_PAUSE_OPEN_MS
    }

    private fun lift(press: AnswerPause.Press, request: ThreadRequest) {
        if (!press.dropped) answerer.answer("s", request, "allow_once", mapOf("optionId" to "allow"))
    }

    private fun tap(request: ThreadRequest) = lift(pause.press(), request)

    @Test
    fun `first request on opening a page or sheet waits and suppresses duplicate announcement`() {
        show(a, a)
        assertTrue(pause.active)
        assertTrue(pause.isOpening)
        assertEquals(ANSWER_PAUSE_OPEN_MS, pause.remainingMs)
        tap(a)
        time += ANSWER_PAUSE_OPEN_MS - 1
        tap(a)
        assertEquals(0, sent)
        time += 1
        assertFalse(pause.active)
        tap(a)
        assertEquals(1, sent)
    }

    @Test
    fun `new items arriving behind the shown request do not re-pause it`() {
        openSettled(a, a)
        val countBefore = pause.count
        show(a, a, b)
        assertFalse(pause.active)
        assertEquals(countBefore, pause.count)
    }

    @Test
    fun `a tap after the page moved by itself is dropped, and not sent later`() {
        openSettled(a, a, b)
        show(b, b)
        assertTrue(pause.active)
        assertFalse(pause.isOpening)
        assertEquals(ANSWER_PAUSE_MS, pause.remainingMs)
        tap(b)
        time += ANSWER_PAUSE_MS - 1
        tap(b)
        time += 10_000
        show(b, b)
        assertEquals(0, sent)

        tap(b)
        assertEquals(1, sent)
    }

    @Test
    fun `a finger already down when the page moves answers nothing, however long it stays`() {
        openSettled(a, a, b)
        val beforeTheMove = pause.press()
        show(b, b)
        val duringThePause = pause.press()
        time += ANSWER_PAUSE_MS * 3
        lift(beforeTheMove, b)
        lift(duringThePause, b)
        assertEquals(0, sent)
    }

    @Test
    fun `answering queued requests one after another is never held up`() {
        openSettled(a, a, b, c)
        val openCount = pause.count
        tap(a)
        show(b, b, c)
        assertFalse(pause.active)
        tap(b)
        show(c, c)
        assertFalse(pause.active)
        tap(c)
        assertEquals(3, sent)
        assertEquals(openCount, pause.count)
    }

    @Test
    fun `picking another item after settling is never held up, and ends a pause`() {
        openSettled(a, a, b, c)
        show(b, a, b, c)
        assertFalse(pause.active)
        show(c, a, c)
        assertTrue(pause.active)
        show(a, a, c)
        assertFalse(pause.active)
        tap(a)
        assertEquals(1, sent)
    }

    @Test
    fun `turning to another item while the page is still opening does not cancel the open pause`() {
        show(a, a, b)
        assertTrue(pause.active)
        show(b, a, b)
        assertTrue(pause.active)
        tap(b)
        assertEquals(0, sent)
        time += ANSWER_PAUSE_OPEN_MS
        assertFalse(pause.active)
        tap(b)
        assertEquals(1, sent)
    }

    @Test
    fun `a request that arrives after the page became empty always waits`() {
        openSettled(a, a)
        pause.show(null, emptyList())
        assertFalse(pause.active)
        show(b, b)
        assertTrue(pause.active)
        assertEquals(ANSWER_PAUSE_OPEN_MS, pause.remainingMs)
        time += ANSWER_PAUSE_OPEN_MS

        tap(b)
        pause.show(null, emptyList())
        show(c, c)
        assertTrue(pause.active)
        assertEquals(ANSWER_PAUSE_OPEN_MS, pause.remainingMs)
    }

    @Test
    fun `a Bot approval, decision, or step after an answered request waits, and blocks the next one too`() {
        openSettled(a, a, b)
        tap(a)
        assertEquals(1, sent)

        // A Bot approval or step takes the dock's place: its answers wait.
        val step = AnswerableItem("step", mayFollowAnswer = false)
        pause.show(step, listOf("step", b.answerKey))
        assertTrue(pause.active)
        assertEquals(ANSWER_PAUSE_MS, pause.remainingMs)

        // Within that pause another request comes up: answering A no longer lets it through.
        show(b, b)
        assertTrue(pause.active)
        tap(b)
        assertEquals(1, sent)

        // If A comes back because its answer did not go through, the user already saw A.
        show(a, a)
        assertFalse(pause.active)
        tap(a)
        assertEquals(2, sent)
    }

    @Test
    fun `a brand new request not previously queued waits even right after an own answer`() {
        openSettled(a, a)
        tap(a)
        assertEquals(1, sent)
        show(b, b)
        assertTrue(pause.active)
        tap(b)
        assertEquals(1, sent)
    }

    @Test
    fun `the page moving on while the shown item still waits is a move by itself`() {
        openSettled(b, a, b, c)
        show(c, b, c)
        assertTrue(pause.active)
    }

    @Test
    fun `a request that finishes loading replaces Open session and always waits`() {
        // Opening with a loading placeholder ("Open session" / "Review"), then loading the request.
        pause.show(AnswerableItem("pending", group = "session", loading = true), listOf("pending"))
        time += ANSWER_PAUSE_OPEN_MS * 2
        assertFalse(pause.active)
        pause.show(AnswerableItem("b", group = "session", loading = false), listOf("b"))
        assertTrue(pause.active)
        assertEquals(ANSWER_PAUSE_OPEN_MS, pause.remainingMs)

        // Same id transitioning from loading = true to loading = false also waits.
        time += ANSWER_PAUSE_OPEN_MS
        pause.show(AnswerableItem("same", group = "other", loading = true), listOf("same"))
        time += ANSWER_PAUSE_OPEN_MS * 2
        pause.show(AnswerableItem("same", group = "other", loading = false), listOf("same"))
        assertTrue(pause.active)
        assertEquals(ANSWER_PAUSE_OPEN_MS, pause.remainingMs)
    }

    @Test
    fun `next step of a task just answered on this device waits`() {
        var answeredStep1 = false
        pause.show(
            AnswerableItem("h1/task/t1::task\treview:r1", group = "h1/task/t1") { answeredStep1 },
            listOf("h1/task/t1::task\treview:r1"),
        )
        time += ANSWER_PAUSE_OPEN_MS
        assertFalse(pause.active)

        answeredStep1 = true
        pause.show(
            AnswerableItem("h1/task/t1::task\tperson:r2", group = "h1/task/t1") { false },
            listOf("h1/task/t1::task\tperson:r2"),
        )
        assertTrue(pause.active)
        assertEquals(ANSWER_PAUSE_MS, pause.remainingMs)
        time += ANSWER_PAUSE_MS
        assertFalse(pause.active)
    }

    @Test
    fun `stacked cards wait on open, on top or middle insert, on reorder, on remote removal, and on full swap`() {
        fun watch(vararg waiting: ThreadRequest) = pause.watch(answerableCards(waiting.toList(), answerer, "s"))
        val d = permission("d")

        // Opening waits.
        watch(a, b, c)
        assertTrue(pause.active)
        assertTrue(pause.isOpening)
        assertEquals(ANSWER_PAUSE_OPEN_MS, pause.remainingMs)
        time += ANSWER_PAUSE_OPEN_MS
        assertFalse(pause.active)

        // Answering the top card here lets the remaining cards stand without pausing, even with a new card below.
        tap(a)
        watch(b, c)
        assertFalse(pause.active)
        watch(b, c, d)
        assertFalse(pause.active)

        // A new card arriving on top pushes existing cards down under the finger -> waits.
        watch(a, b, c, d)
        assertTrue(pause.active)
        assertFalse(pause.isOpening)
        assertEquals(ANSWER_PAUSE_MS, pause.remainingMs)
        time += ANSWER_PAUSE_MS
        assertFalse(pause.active)

        // Inserting in the middle waits.
        val e = permission("e")
        watch(a, e, b, c, d)
        assertTrue(pause.active)
        time += ANSWER_PAUSE_MS

        // Reordering waits.
        watch(e, a, b, c, d)
        assertTrue(pause.active)
        time += ANSWER_PAUSE_MS

        // A card handled elsewhere waits.
        watch(e, a, b, d)
        assertTrue(pause.active)
        time += ANSWER_PAUSE_MS

        // Replacing all cards waits even if the prior one was answered here.
        watch(a)
        time += ANSWER_PAUSE_MS
        tap(a)
        watch(b)
        assertTrue(pause.active)
        time += ANSWER_PAUSE_MS
        assertFalse(pause.active)
    }

    @Test
    fun `stacked cards pause when a loading card finishes loading`() {
        pause.watch(listOf(AnswerableItem("card-1", loading = true)))
        time += ANSWER_PAUSE_OPEN_MS * 2
        assertFalse(pause.active)

        pause.watch(listOf(AnswerableItem("card-1", loading = false)))
        assertTrue(pause.active)
        assertEquals(ANSWER_PAUSE_OPEN_MS, pause.remainingMs)
    }

    private fun comesUp(request: ThreadRequest, keyboardUp: Boolean = false) = pause.show(
        AnswerableItem(request.answerKey) { answerer.answeredHere("s", request) },
        listOf(request.answerKey),
        keyboardUp,
    )

    @Test
    fun `a request that comes up over the composer waits and announces itself`() {
        pause.composer(draft = "")
        val meantForTheComposer = pause.press()
        comesUp(a)
        assertTrue(pause.active)
        assertFalse(pause.isOpening)
        assertEquals(ANSWER_PAUSE_OPEN_MS, pause.remainingMs)
        lift(meantForTheComposer, a)
        time += ANSWER_PAUSE_OPEN_MS - 1
        tap(a)
        assertEquals(0, sent)
        time += 1
        tap(a)
        assertEquals(1, sent)
    }

    @Test
    fun `returning from Reply instead composer back to the same request waits`() {
        openSettled(a, a)
        pause.composer(draft = "Hello", opening = true)
        comesUp(a, keyboardUp = true)
        assertTrue(pause.active)
        assertEquals(ANSWER_PAUSE_OPEN_WHILE_WRITING_MS, pause.remainingMs)
        tap(a)
        assertEquals(0, sent)
        time += ANSWER_PAUSE_OPEN_WHILE_WRITING_MS
        tap(a)
        assertEquals(1, sent)
    }

    @Test
    fun `the pause of a request that comes up while writing counts from when the keyboard has gone`() {
        pause.composer(draft = "Hel")
        comesUp(a, keyboardUp = true)
        pause.settle(moving = true, place = 900)
        time += ANSWER_PAUSE_OPEN_WHILE_WRITING_MS + 200
        pause.settle(moving = true, place = 400)
        tap(a)
        pause.settle(moving = false, place = 0)
        time += ANSWER_PAUSE_OPEN_WHILE_WRITING_MS - 1
        tap(a)
        assertEquals(0, sent)
        time += 1
        tap(a)
        assertEquals(1, sent)
    }

    @Test
    fun `a keyboard that stays does not hold answers back for ever`() {
        pause.composer(draft = "")
        comesUp(a, keyboardUp = true)
        repeat(100) {
            pause.settle(moving = true, place = 900)
            time += 100
        }
        assertFalse(pause.active)
    }

    @Test
    fun `typing on an outside keyboard counts as writing for a while`() {
        pause.composer(draft = "")
        pause.composer(draft = "H")
        comesUp(a)
        assertEquals(ANSWER_PAUSE_OPEN_WHILE_WRITING_MS, pause.remainingMs)
        pause.composer(draft = "H")
        time += 10_000
        comesUp(b)
        assertEquals(ANSWER_PAUSE_OPEN_MS, pause.remainingMs)
    }

    @Test
    fun `a session that already waits still pauses on initial open and suppresses duplicate announcement`() {
        pause.composer(draft = "", opening = true)
        comesUp(a)
        assertTrue(pause.active)
        assertTrue(pause.isOpening)
        assertEquals(ANSWER_PAUSE_OPEN_MS, pause.remainingMs)
        time += ANSWER_PAUSE_OPEN_MS
        assertFalse(pause.active)
    }

    @Test
    fun `answers always recover after background, reconnect, or screen rotation`() {
        // Opening pause finishes cleanly after background time passes.
        show(a, a)
        assertTrue(pause.active)
        time += 60_000L
        assertFalse(pause.active)
        tap(a)
        assertEquals(1, sent)

        // Reconnect: same request re-shown after a brief offline loading or empty moment recovers.
        pause.show(null, emptyList())
        show(b, b)
        assertTrue(pause.active)
        pause.settle(moving = false, place = 100) // Simulated layout/rotation height change during pause.
        time += ANSWER_PAUSE_OPEN_MS
        assertFalse(pause.active)
        tap(b)
        assertEquals(2, sent)

        // Settled request redrawn after rotation/reconnect does not re-pause.
        val settledCount = pause.count
        show(b, b)
        assertFalse(pause.active)
        assertEquals(settledCount, pause.count)
    }

    @Test
    fun `a key that went down before the answers or during the pause presses nothing`() {
        pause.composer(draft = "")
        comesUp(a)
        assertTrue(pause.dropsKey(down = false, repeated = false))
        assertTrue(pause.dropsKey(down = true, repeated = false))
        time += ANSWER_PAUSE_OPEN_MS
        assertTrue(pause.dropsKey(down = true, repeated = true))
        assertTrue(pause.dropsKey(down = false, repeated = false))
        assertTrue(pause.dropsKey(down = true, repeated = true))
        assertTrue(pause.dropsKey(down = false, repeated = false))

        assertFalse(pause.dropsKey(down = true, repeated = false))
        assertFalse(pause.dropsKey(down = false, repeated = false))
    }
}
