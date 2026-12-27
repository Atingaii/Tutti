package cn.sparkon.tutti.ui.common

import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.input.nestedscroll.NestedScrollSource
import androidx.compose.ui.unit.Velocity
import kotlinx.coroutines.test.runTest
import org.junit.jupiter.api.Assertions.assertEquals
import org.junit.jupiter.api.Assertions.assertTrue
import org.junit.jupiter.api.Test

class ModalBottomSheetScrollBarrierTest {

    @Test
    fun `downward post-scroll overscroll at top of list is fully consumed and never reaches sheet`() {
        val consumed = SheetScrollDismissBarrier.onPostScroll(
            consumed = Offset.Zero,
            available = Offset(x = 0f, y = 140f),
            source = NestedScrollSource.UserInput,
        )
        assertEquals(Offset(0f, 140f), consumed)

        // Horizontal remainder must stay untouched for pagers and horizontal strips.
        val diagonal = SheetScrollDismissBarrier.onPostScroll(
            consumed = Offset(10f, 0f),
            available = Offset(x = 32f, y = 85f),
            source = NestedScrollSource.UserInput,
        )
        assertEquals(Offset(0f, 85f), diagonal)
    }

    @Test
    fun `fast downward fling hitting top of list consumes residual velocity so sheet does not dismiss`() = runTest {
        val consumed = SheetScrollDismissBarrier.onPostFling(
            consumed = Velocity(x = 0f, y = 1_400f),
            available = Velocity(x = 0f, y = 4_800f),
        )
        assertEquals(Velocity(0f, 4_800f), consumed)

        // Simulate chaining into Material 3's sheet nested scroll connection:
        // parent receives (available - consumed) and must see zero downward velocity.
        val parentAvailable = Velocity(x = 600f, y = 3_200f) - SheetScrollDismissBarrier.onPostFling(
            consumed = Velocity(x = 0f, y = 800f),
            available = Velocity(x = 600f, y = 3_200f),
        )
        assertEquals(0f, parentAvailable.y, 0.001f)
        assertEquals(600f, parentAvailable.x, 0.001f)
    }

    @Test
    fun `upward scroll and upward fling are never blocked so partially expanded sheets can still expand`() = runTest {
        assertEquals(
            Offset.Zero,
            SheetScrollDismissBarrier.onPreScroll(
                available = Offset(0f, -120f),
                source = NestedScrollSource.UserInput,
            ),
        )
        assertEquals(
            Offset.Zero,
            SheetScrollDismissBarrier.onPostScroll(
                consumed = Offset.Zero,
                available = Offset(0f, -180f),
                source = NestedScrollSource.UserInput,
            ),
        )
        assertEquals(
            Velocity.Zero,
            SheetScrollDismissBarrier.onPreFling(available = Velocity(0f, -2_500f)),
        )
        assertEquals(
            Velocity.Zero,
            SheetScrollDismissBarrier.onPostFling(
                consumed = Velocity.Zero,
                available = Velocity(0f, -2_500f),
            ),
        )
    }

    @Test
    fun `protected sheet body drag classifier blocks vertical drags while preserving taps and horizontal swipes`() {
        val slop = 21f

        // Small jitter below touch slop stays undecided so clicks and long presses fire normally.
        assertEquals(SheetBodyDragDecision.UNDECIDED, decideSheetBodyDrag(totalDx = 4f, totalDy = 12f, touchSlop = slop))
        assertEquals(SheetBodyDragDecision.UNDECIDED, decideSheetBodyDrag(totalDx = -15f, totalDy = -20.5f, touchSlop = slop))

        // Vertical drag at or past touch slop (downward or upward) is consumed before parent Surface.draggable.
        assertEquals(SheetBodyDragDecision.CONSUME_VERTICAL, decideSheetBodyDrag(totalDx = 0f, totalDy = 21f, touchSlop = slop))
        assertEquals(SheetBodyDragDecision.CONSUME_VERTICAL, decideSheetBodyDrag(totalDx = 14f, totalDy = 36f, touchSlop = slop))
        assertEquals(SheetBodyDragDecision.CONSUME_VERTICAL, decideSheetBodyDrag(totalDx = -8f, totalDy = -28f, touchSlop = slop))

        // Horizontal swipe past touch slop releases so horizontal breadcrumbs/pagers work uninterrupted.
        assertEquals(SheetBodyDragDecision.RELEASE_HORIZONTAL, decideSheetBodyDrag(totalDx = 24f, totalDy = 6f, touchSlop = slop))
        assertEquals(SheetBodyDragDecision.RELEASE_HORIZONTAL, decideSheetBodyDrag(totalDx = -30f, totalDy = 10f, touchSlop = slop))
    }

    @Test
    fun `top clearance keeps tall sheets comfortably below status bar and display cutout`() {
        assertTrue(computeSheetTopClearanceDp(0f) >= 48f)
        assertEquals(64f, computeSheetTopClearanceDp(40f), 0.001f)
    }

    @Test
    fun `host folder browser keeps 240dp floor when keyboard is closed and relaxes to 120dp when IME is open`() {
        assertEquals(240f, hostFolderListMinHeightDp(imeVisible = false), 0.001f)
        assertEquals(120f, hostFolderListMinHeightDp(imeVisible = true), 0.001f)
    }
}
