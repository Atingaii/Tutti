package cn.sparkon.tutti.ui.home

import org.junit.jupiter.api.Assertions.assertEquals
import org.junit.jupiter.api.Assertions.assertNotNull
import org.junit.jupiter.api.Assertions.assertNull
import org.junit.jupiter.api.Assertions.assertTrue
import org.junit.jupiter.api.Test
import sh.kettu.kit.model.HostCache
import sh.kettu.kit.model.Project

class VerticalDragReorderStateTest {

    private data class CommitRecord(
        val fromIndex: Int,
        val toIndex: Int,
        val initial: List<String>,
        val final: List<String>,
    )

    private fun buildLayout(
        keys: List<String>,
        heights: Map<String, Int> = emptyMap(),
        defaultHeight: Int = 100,
        gap: Int = 0,
        startIndex: Int = 0,
        startOffset: Int = 0,
        viewportStart: Int = 0,
        viewportEnd: Int = 1000,
        prefixSlots: List<VerticalDragItemSlot> = emptyList(),
        suffixSlots: List<VerticalDragItemSlot> = emptyList(),
    ): VerticalDragLayoutSnapshot {
        val slots = ArrayList<VerticalDragItemSlot>(prefixSlots.size + keys.size + suffixSlots.size)
        slots.addAll(prefixSlots)
        var offset = startOffset
        keys.forEachIndexed { idx, key ->
            val size = heights[key] ?: defaultHeight
            slots.add(
                VerticalDragItemSlot(
                    key = key,
                    index = startIndex + idx,
                    offset = offset,
                    size = size,
                ),
            )
            offset += size + gap
        }
        slots.addAll(suffixSlots)
        return VerticalDragLayoutSnapshot(
            visibleItems = slots,
            viewportStartOffset = viewportStart,
            viewportEndOffset = viewportEnd,
        )
    }

    @Test
    fun `dragging middle project down past last project keeps new order and commits`() {
        val initial = listOf("h1/A", "h1/B", "h1/C")
        var snapshot = buildLayout(initial)
        var pinCount = 0
        var swapHaptics = 0
        var commit: CommitRecord? = null

        val state = VerticalDragReorderState(
            layoutSnapshot = { snapshot },
            pinViewport = { pinCount++ },
            onStartHaptic = {},
            onSwapHaptic = { swapHaptics++ },
        )

        state.startDrag("list_single_h1:unpin", "h1/B", initial) { from, to, start, end ->
            commit = CommitRecord(from, to, start, end)
        }

        // Cross C's midpoint (C is at 200..300, center 250; B starts at 100..200, center 150).
        state.onDragDelta(deltaY = 105f, edgeThresholdPx = 68f)

        // Downward swap must NOT be reversed synchronously by the upward branch.
        assertEquals(listOf("h1/A", "h1/C", "h1/B"), state.workingOrder)
        assertEquals(5f, state.dragOffsetY, 0.001f)
        assertEquals(1, swapHaptics)
        assertEquals(1, pinCount)

        // High-refresh-rate pointer events arriving BEFORE Compose re-lays out must not undo the swap.
        state.onDragDelta(deltaY = 4f, edgeThresholdPx = 68f)
        assertEquals(listOf("h1/A", "h1/C", "h1/B"), state.workingOrder)
        assertEquals(9f, state.dragOffsetY, 0.001f)
        assertEquals(1, swapHaptics)

        // Compose finishes laying out the new workingOrder.
        snapshot = buildLayout(state.workingOrder!!)
        state.onFrame(edgeThresholdPx = 68f)
        assertEquals(listOf("h1/A", "h1/C", "h1/B"), state.workingOrder)
        assertEquals(9f, state.dragOffsetY, 0.001f)

        state.endDrag(cancelled = false)

        assertNotNull(commit)
        assertEquals(1, commit!!.fromIndex)
        assertEquals(2, commit!!.toIndex)
        assertEquals(initial, commit!!.initial)
        assertEquals(listOf("h1/A", "h1/C", "h1/B"), commit!!.final)
        assertNull(state.draggingItemKey)
        assertNull(state.workingOrder)
    }

    @Test
    fun `dragging middle project up past first project does not reverse before layout sync`() {
        val initial = listOf("h1/A", "h1/B", "h1/C")
        var snapshot = buildLayout(initial)
        var commit: CommitRecord? = null

        val state = VerticalDragReorderState(
            layoutSnapshot = { snapshot },
            pinViewport = {},
            onStartHaptic = {},
            onSwapHaptic = {},
        )

        state.startDrag("list_single_h1:unpin", "h1/B", initial) { from, to, start, end ->
            commit = CommitRecord(from, to, start, end)
        }

        state.onDragDelta(deltaY = -105f, edgeThresholdPx = 68f)
        assertEquals(listOf("h1/B", "h1/A", "h1/C"), state.workingOrder)
        assertEquals(-5f, state.dragOffsetY, 0.001f)

        // Extra move event before Compose finishes layout must NOT reverse the upward swap either.
        state.onDragDelta(deltaY = -3f, edgeThresholdPx = 68f)
        assertEquals(listOf("h1/B", "h1/A", "h1/C"), state.workingOrder)
        assertEquals(-8f, state.dragOffsetY, 0.001f)

        snapshot = buildLayout(state.workingOrder!!)
        state.onFrame(edgeThresholdPx = 68f)
        state.endDrag(cancelled = false)

        assertEquals(
            CommitRecord(1, 0, initial, listOf("h1/B", "h1/A", "h1/C")),
            commit,
        )
    }

    @Test
    fun `dragging first item down across multiple rows reaches bottom and commits`() {
        val initial = listOf("A", "B", "C", "D")
        var snapshot = buildLayout(initial)
        var commit: CommitRecord? = null

        val state = VerticalDragReorderState(
            layoutSnapshot = { snapshot },
            pinViewport = {},
            onStartHaptic = {},
            onSwapHaptic = {},
        )

        state.startDrag("g", "A", initial) { from, to, start, end ->
            commit = CommitRecord(from, to, start, end)
        }

        // Step 1: A -> past B
        state.onDragDelta(105f, 68f)
        assertEquals(listOf("B", "A", "C", "D"), state.workingOrder)
        snapshot = buildLayout(state.workingOrder!!)

        // Step 2: A -> past C
        state.onDragDelta(100f, 68f)
        assertEquals(listOf("B", "C", "A", "D"), state.workingOrder)
        snapshot = buildLayout(state.workingOrder!!)

        // Step 3: A -> past D
        state.onDragDelta(100f, 68f)
        assertEquals(listOf("B", "C", "D", "A"), state.workingOrder)
        snapshot = buildLayout(state.workingOrder!!)

        state.endDrag(cancelled = false)
        assertEquals(
            CommitRecord(0, 3, initial, listOf("B", "C", "D", "A")),
            commit,
        )
    }

    @Test
    fun `fast single-delta downward swipe across two rows settles via onFrame without extra pointer move`() {
        val initial = listOf("A", "B", "C", "D")
        var snapshot = buildLayout(initial)
        var commit: CommitRecord? = null

        val state = VerticalDragReorderState(
            layoutSnapshot = { snapshot },
            pinViewport = {},
            onStartHaptic = {},
            onSwapHaptic = {},
        )

        state.startDrag("g", "A", initial) { from, to, start, end ->
            commit = CommitRecord(from, to, start, end)
        }

        // One large downward drag crossing both B (center 150) and C (center 250) to center 310.
        state.onDragDelta(260f, 68f)
        assertEquals(listOf("B", "A", "C", "D"), state.workingOrder)
        assertEquals(160f, state.dragOffsetY, 0.001f)

        // Frame 1 lays out [B, A, C, D]; onFrame advances A past C automatically.
        snapshot = buildLayout(state.workingOrder!!)
        state.onFrame(68f)
        assertEquals(listOf("B", "C", "A", "D"), state.workingOrder)
        assertEquals(60f, state.dragOffsetY, 0.001f)

        // Frame 2 lays out [B, C, A, D]; A's center (200 + 50 + 60 = 310) is above D's center (350).
        snapshot = buildLayout(state.workingOrder!!)
        state.onFrame(68f)
        assertEquals(listOf("B", "C", "A", "D"), state.workingOrder)

        state.endDrag(cancelled = false)
        assertEquals(CommitRecord(0, 2, initial, listOf("B", "C", "A", "D")), commit)
    }

    @Test
    fun `dragging down then reversing direction up updates order cleanly`() {
        val initial = listOf("A", "B", "C")
        var snapshot = buildLayout(initial)
        var commit: CommitRecord? = null

        val state = VerticalDragReorderState(
            layoutSnapshot = { snapshot },
            pinViewport = {},
            onStartHaptic = {},
            onSwapHaptic = {},
        )

        state.startDrag("g", "B", initial) { from, to, start, end ->
            commit = CommitRecord(from, to, start, end)
        }

        // Down past C
        state.onDragDelta(110f, 68f)
        assertEquals(listOf("A", "C", "B"), state.workingOrder)
        snapshot = buildLayout(state.workingOrder!!)

        // Back up past C
        state.onDragDelta(-120f, 68f)
        assertEquals(listOf("A", "B", "C"), state.workingOrder)
        snapshot = buildLayout(state.workingOrder!!)

        // Continue up past A
        state.onDragDelta(-100f, 68f)
        assertEquals(listOf("B", "A", "C"), state.workingOrder)
        snapshot = buildLayout(state.workingOrder!!)

        state.endDrag(cancelled = false)
        assertEquals(CommitRecord(1, 0, initial, listOf("B", "A", "C")), commit)
    }

    @Test
    fun `variable-height rows with gap preserve exact visual position on downward and upward swaps`() {
        val initial = listOf("A", "B", "C")
        val heights = mapOf("A" to 90, "B" to 80, "C" to 140)
        val gap = 8
        var snapshot = buildLayout(initial, heights = heights, gap = gap)

        val state = VerticalDragReorderState(
            layoutSnapshot = { snapshot },
            pinViewport = {},
            onStartHaptic = {},
            onSwapHaptic = {},
        )

        state.startDrag("g", "B", initial) { _, _, _, _ -> }

        // B is at 98..178 (center 138), C is at 186..326 (center 256).
        // Drag B down +120 -> visual top = 98 + 120 = 218, visual center = 258 > 256.
        val expectedVisualTopDown = 98f + 120f
        state.onDragDelta(120f, 68f)
        assertEquals(listOf("A", "C", "B"), state.workingOrder)

        // After layout: A(0..90), C(98..238), B(246..326).
        snapshot = buildLayout(state.workingOrder!!, heights = heights, gap = gap)
        val newBSlot = snapshot.visibleItems.first { it.key == "B" }
        assertEquals(246, newBSlot.offset)
        assertEquals(expectedVisualTopDown, newBSlot.offset + state.dragOffsetY, 0.001f)

        // Layout catches up -> must not oscillate back up.
        state.onFrame(68f)
        assertEquals(listOf("A", "C", "B"), state.workingOrder)

        // Now drag B back up by -95 -> visual top = 218 - 95 = 123, visual center = 163 < C.center (168).
        val expectedVisualTopUp = expectedVisualTopDown - 95f
        state.onDragDelta(-95f, 68f)
        assertEquals(listOf("A", "B", "C"), state.workingOrder)

        snapshot = buildLayout(state.workingOrder!!, heights = heights, gap = gap)
        val restoredBSlot = snapshot.visibleItems.first { it.key == "B" }
        assertEquals(98, restoredBSlot.offset)
        assertEquals(expectedVisualTopUp, restoredBSlot.offset + state.dragOffsetY, 0.001f)
    }

    @Test
    fun `non-group LazyColumn headers and other buckets do not break sync or group isolation`() {
        val initial = listOf("h1/A", "h1/B", "h1/C")
        val headers = listOf(
            VerticalDragItemSlot(key = "home_greeting", index = 0, offset = 0, size = 80),
            VerticalDragItemSlot(key = "host_hdr_h1", index = 1, offset = 80, size = 40),
            VerticalDragItemSlot(key = "h1/:none", index = 2, offset = 120, size = 60),
        )
        var snapshot = buildLayout(
            keys = initial,
            startIndex = 3,
            startOffset = 180,
            prefixSlots = headers,
        )

        val state = VerticalDragReorderState(
            layoutSnapshot = { snapshot },
            pinViewport = {},
            onStartHaptic = {},
            onSwapHaptic = {},
        )

        state.startDrag("list_host_h1:unpin", "h1/B", initial) { _, _, _, _ -> }
        state.onDragDelta(105f, 68f)

        assertEquals(listOf("h1/A", "h1/C", "h1/B"), state.workingOrder)
        assertEquals(
            listOf("h1/A", "h1/C", "h1/B"),
            state.orderedForGroup("list_host_h1:unpin", initial) { it },
        )
        // Other buckets remain untouched.
        val pinned = listOf("h1/P1", "h1/P2")
        assertEquals(
            pinned,
            state.orderedForGroup("list_host_h1:pin", pinned) { it },
        )
    }

    @Test
    fun `releasing immediately after downward swap before next layout pass still commits`() {
        val initial = listOf("h1/A", "h1/B", "h1/C")
        val snapshot = buildLayout(initial)
        var commit: CommitRecord? = null

        val state = VerticalDragReorderState(
            layoutSnapshot = { snapshot },
            pinViewport = {},
            onStartHaptic = {},
            onSwapHaptic = {},
        )

        state.startDrag("g", "h1/B", initial) { from, to, start, end ->
            commit = CommitRecord(from, to, start, end)
        }
        state.onDragDelta(105f, 68f)
        // Release before layout updates.
        state.endDrag(cancelled = false)

        assertEquals(CommitRecord(1, 2, initial, listOf("h1/A", "h1/C", "h1/B")), commit)
    }

    @Test
    fun `cancelled drag clears state without committing`() {
        val initial = listOf("A", "B", "C")
        val snapshot = buildLayout(initial)
        var committed = false

        val state = VerticalDragReorderState(
            layoutSnapshot = { snapshot },
            pinViewport = {},
            onStartHaptic = {},
            onSwapHaptic = {},
        )

        state.startDrag("g", "B", initial) { _, _, _, _ -> committed = true }
        state.onDragDelta(105f, 68f)
        state.endDrag(cancelled = true)

        assertEquals(false, committed)
        assertNull(state.draggingItemKey)
        assertNull(state.workingOrder)
        assertEquals(0f, state.dragOffsetY, 0.001f)
        assertEquals(0f, state.overscrollVelocity, 0.001f)
    }

    @Test
    fun `bottom edge auto-scroll triggers downward swap and keeps overscroll projected while awaiting layout`() {
        val initial = listOf("A", "B", "C")
        // Viewport 0..250: B at 100..200, C at 200..300.
        var snapshot = buildLayout(initial, viewportStart = 0, viewportEnd = 250)

        val state = VerticalDragReorderState(
            layoutSnapshot = { snapshot },
            pinViewport = {},
            onStartHaptic = {},
            onSwapHaptic = {},
        )

        state.startDrag("g", "B", initial) { _, _, _, _ -> }

        // Drag down 45px: B bottom is 245 (> 250 - 68 = 182), triggering downward overscroll.
        state.onDragDelta(45f, edgeThresholdPx = 68f)
        assertTrue(state.overscrollVelocity > 0f)
        assertEquals(initial, state.workingOrder)

        // Simulate list scrolling down by 60px (item offsets shift by -60, consumedY = +60).
        snapshot = buildLayout(initial, startOffset = -60, viewportStart = 0, viewportEnd = 250)
        state.onAutoScrolled(consumedY = 60f, edgeThresholdPx = 68f)

        // B visual center = (-60 + 100) + 50 + (45 + 60) = 195 > C center (-60 + 200 + 50 = 190) -> swaps!
        assertEquals(listOf("A", "C", "B"), state.workingOrder)
        assertTrue(state.overscrollVelocity > 0f)

        // Another delta before layout sync keeps positive bottom-edge overscroll using projected offset.
        state.onDragDelta(2f, edgeThresholdPx = 68f)
        assertEquals(listOf("A", "C", "B"), state.workingOrder)
        assertTrue(state.overscrollVelocity > 0f)

        // If dragged item leaves visible items, overscrollVelocity clears safely.
        snapshot = VerticalDragLayoutSnapshot(emptyList(), 0, 250)
        state.onDragDelta(1f, edgeThresholdPx = 68f)
        assertEquals(0f, state.overscrollVelocity, 0.001f)
    }

    @Test
    fun `committed downward reorder maps cleanly to HostCache moveProject semantics`() {
        val cache = HostCache()
        cache.loadProjects(
            listOf(
                Project(path = "/a", name = "A", order = 0.0, movable = true),
                Project(path = "/b", name = "B", order = 1.0, movable = true),
                Project(path = "/c", name = "C", order = 2.0, movable = true),
            ),
        )
        val initial = listOf("h1//a", "h1//b", "h1//c")
        val snapshot = buildLayout(initial)
        var commit: CommitRecord? = null

        val state = VerticalDragReorderState(
            layoutSnapshot = { snapshot },
            pinViewport = {},
            onStartHaptic = {},
            onSwapHaptic = {},
        )

        state.startDrag("list_single_h1:unpin", "h1//b", initial) { from, to, start, end ->
            commit = CommitRecord(from, to, start, end)
        }
        state.onDragDelta(105f, 68f)
        state.endDrag(cancelled = false)

        val record = commit!!
        val prefix = "h1/"
        val movedPath = record.initial[record.fromIndex].removePrefix(prefix)
        val beforePath = record.final.getOrNull(record.toIndex + 1)?.removePrefix(prefix)
        assertEquals("/b", movedPath)
        assertNull(beforePath)
        assertTrue(cache.moveProject(movedPath, before = beforePath))
        assertEquals(listOf("/a", "/c", "/b"), cache.projects.map { it.path })
    }
}
