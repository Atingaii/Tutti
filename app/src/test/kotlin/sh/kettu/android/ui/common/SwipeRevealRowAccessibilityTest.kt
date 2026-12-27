package cn.sparkon.tutti.ui.common

import androidx.compose.ui.graphics.Color
import androidx.compose.ui.semantics.CustomAccessibilityAction
import org.junit.jupiter.api.Assertions.assertEquals
import org.junit.jupiter.api.Assertions.assertTrue
import org.junit.jupiter.api.Test
import cn.sparkon.tutti.theme.KettuIcon

class SwipeRevealRowAccessibilityTest {

    @Test
    fun `buildSwipeAccessibilityActions mirrors leading then trailing labels and order and returns empty when none`() {
        assertTrue(
            buildSwipeAccessibilityActions(
                leadingActions = emptyList(),
                trailingActions = emptyList(),
                onInvoke = {},
            ).isEmpty(),
        )

        val log = mutableListOf<String>()
        val pin = SwipeRowAction(
            icon = KettuIcon.Pin,
            label = "Pin",
            backgroundColor = Color.Blue,
            onClick = { log += "pin" },
        )
        val markRead = SwipeRowAction(
            icon = KettuIcon.CheckDouble,
            label = "Mark as read",
            backgroundColor = Color.Green,
            onClick = { log += "read" },
        )
        val archive = SwipeRowAction(
            icon = KettuIcon.Archive,
            label = "Archive",
            backgroundColor = Color.Gray,
            onClick = { log += "archive" },
        )
        val delete = SwipeRowAction(
            icon = KettuIcon.Trash,
            label = "Delete",
            backgroundColor = Color.Red,
            onClick = { log += "delete" },
        )

        val actions = buildSwipeAccessibilityActions(
            leadingActions = listOf(pin, markRead),
            trailingActions = listOf(archive, delete),
            onInvoke = { action ->
                log += "close"
                action.onClick()
            },
        )

        assertEquals(listOf("Pin", "Mark as read", "Archive", "Delete"), actions.map { it.label })

        // Invoking each accessibility action routes through the shared onInvoke callback once and returns true.
        assertTrue(actions[0].action())
        assertTrue(actions[3].action())
        assertEquals(listOf("close", "pin", "close", "delete"), log)
    }

    @Test
    fun `buildSwipeAccessibilityActions handles trailing-only and skips blank labels`() {
        val invoked = mutableListOf<String>()
        val blank = SwipeRowAction(
            icon = KettuIcon.Archive,
            label = "   ",
            backgroundColor = Color.Gray,
            onClick = { invoked += "blank" },
        )
        val dismiss = SwipeRowAction(
            icon = KettuIcon.Archive,
            label = "Dismiss",
            backgroundColor = Color.Blue,
            onClick = { invoked += "dismiss-with-undo" },
        )

        val actions = buildSwipeAccessibilityActions(
            leadingActions = emptyList(),
            trailingActions = listOf(blank, dismiss),
            onInvoke = { it.onClick() },
        )

        assertEquals(listOf("Dismiss"), actions.map { it.label })
        assertTrue(actions.single().action())
        assertEquals(listOf("dismiss-with-undo"), invoked)
    }

    @Test
    fun `mergeSwipeAccessibilityActions places swipe actions before reorder actions without overwriting either`() {
        val invoked = mutableListOf<String>()
        val swipe = buildSwipeAccessibilityActions(
            leadingActions = emptyList(),
            trailingActions = listOf(
                SwipeRowAction(
                    icon = KettuIcon.CheckDouble,
                    label = "Mark as read",
                    backgroundColor = Color.Blue,
                    onClick = { invoked += "mark-read" },
                ),
            ),
            onInvoke = { it.onClick() },
        )
        val reorder = listOf(
            CustomAccessibilityAction("Move up") {
                invoked += "move-up"
                true
            },
            CustomAccessibilityAction("Move down") {
                invoked += "move-down"
                true
            },
        )

        val merged = mergeSwipeAccessibilityActions(swipe, reorder)
        assertEquals(listOf("Mark as read", "Move up", "Move down"), merged.map { it.label })
        assertTrue(merged[0].action())
        assertTrue(merged[1].action())
        assertTrue(merged[2].action())
        assertEquals(listOf("mark-read", "move-up", "move-down"), invoked)

        assertEquals(listOf("Move up", "Move down"), mergeSwipeAccessibilityActions(emptyList(), reorder).map { it.label })
        assertEquals(listOf("Mark as read"), mergeSwipeAccessibilityActions(swipe, emptyList()).map { it.label })
        assertTrue(mergeSwipeAccessibilityActions(emptyList(), emptyList()).isEmpty())
    }
}
