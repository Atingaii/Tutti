package cn.sparkon.tutti.ui.session

import androidx.compose.foundation.gestures.animateScrollBy
import androidx.compose.foundation.gestures.scrollBy
import androidx.compose.foundation.lazy.LazyListLayoutInfo
import androidx.compose.foundation.lazy.LazyListState
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.input.nestedscroll.NestedScrollConnection
import androidx.compose.ui.input.nestedscroll.NestedScrollSource
import kotlinx.coroutines.delay
import sh.kettu.kit.model.ThreadScrollSettlePlan

/** Direction of a user-initiated scroll gesture observed on a transcript list. */
internal enum class UserScrollDirection {
    NONE,
    UP,
    DOWN,
}

/**
 * Tracks user drag and fling gestures via [NestedScrollConnection].
 * Programmatic scrolls (scrollToItem, animateScrollToItem, requestScrollToItem, scrollBy) do not
 * pass through nested scroll, so they never report a user scroll direction.
 */
internal class ReaderScroll : NestedScrollConnection {
    private var moved = false
    private var direction = UserScrollDirection.NONE

    override fun onPostScroll(
        consumed: Offset,
        available: Offset,
        source: NestedScrollSource,
    ): Offset {
        val deltaY = when {
            consumed.y != 0f -> consumed.y
            available.y != 0f -> available.y
            else -> 0f
        }
        if (deltaY != 0f) {
            moved = true
            // Positive Y means finger moved down (scrolling up toward earlier messages);
            // negative Y means finger moved up (scrolling down toward the latest messages).
            direction = if (deltaY > 0f) UserScrollDirection.UP else UserScrollDirection.DOWN
        }
        return Offset.Zero
    }

    fun peekMoved(): Boolean = moved

    fun clear() {
        moved = false
        direction = UserScrollDirection.NONE
    }

    fun take(): UserScrollDirection {
        if (!moved) return UserScrollDirection.NONE
        val result = direction
        moved = false
        direction = UserScrollDirection.NONE
        return result
    }
}

/** Strategy for keeping a bottom-latched transcript pinned to the tail during streaming. */
internal enum class TranscriptFollowScrollMode {
    /** No scroll adjustment needed. */
    NONE,

    /** Tail item is visible with a finite pixel gap; apply synchronously via `dispatchRawDelta`. */
    RAW_DELTA,

    /** Tail item lies below the viewport (`Int.MAX_VALUE`); snap via tracked `scrollToEnd`. */
    JUMP_TO_END,
}

/** Outcome of evaluating follow-bottom state after a transcript layout or scroll update. */
internal data class TranscriptFollowUpdate(
    val nextFollowBottom: Boolean,
    val cancelActiveScroll: Boolean,
    val clearHasNewBelow: Boolean,
    val scrollToEndNow: Boolean,
    val scrollMode: TranscriptFollowScrollMode = if (scrollToEndNow) {
        TranscriptFollowScrollMode.JUMP_TO_END
    } else {
        TranscriptFollowScrollMode.NONE
    },
    val rawDeltaPx: Int = 0,
)

/**
 * Pure follow-bottom policy shared by SessionScreen and BotChatScreen.
 *
 * Rules:
 * - User scrolling UP detaches from bottom as soon as the tail moves beyond [bottomTolerancePx],
 *   preventing snap-back on short transcripts whose top lies within [followSlopPx] of the bottom.
 * - User scrolling DOWN re-attaches when within [followSlopPx] of the bottom.
 * - Non-gesture layout changes (older history prepend, outline/search/request jumps, row collapse)
 *   never silently re-enable followBottom, and never auto-scroll while an older-page anchor is
 *   pending.
 */
internal fun resolveTranscriptFollowAction(
    followBottom: Boolean,
    userScroll: UserScrollDirection,
    isScrollInProgress: Boolean,
    isLoadingOlderAnchorPending: Boolean,
    distanceToEndPx: Int,
    followSlopPx: Float,
    bottomTolerancePx: Int = ThreadScrollSettlePlan.BOTTOM_TOLERANCE_PX,
): TranscriptFollowUpdate = when (userScroll) {
    UserScrollDirection.UP -> {
        val nextFollow = if (distanceToEndPx > bottomTolerancePx) false else followBottom
        TranscriptFollowUpdate(
            nextFollowBottom = nextFollow,
            cancelActiveScroll = true,
            clearHasNewBelow = false,
            scrollToEndNow = false,
        )
    }
    UserScrollDirection.DOWN -> {
        val atBottomNow = distanceToEndPx <= followSlopPx
        TranscriptFollowUpdate(
            nextFollowBottom = atBottomNow,
            cancelActiveScroll = true,
            clearHasNewBelow = atBottomNow,
            scrollToEndNow = false,
        )
    }
    UserScrollDirection.NONE -> {
        val shouldFollowTail = followBottom &&
            !isScrollInProgress &&
            !isLoadingOlderAnchorPending &&
            distanceToEndPx > bottomTolerancePx
        val scrollMode = when {
            !shouldFollowTail -> TranscriptFollowScrollMode.NONE
            distanceToEndPx in 1 until Int.MAX_VALUE -> TranscriptFollowScrollMode.RAW_DELTA
            else -> TranscriptFollowScrollMode.JUMP_TO_END
        }
        TranscriptFollowUpdate(
            nextFollowBottom = followBottom,
            cancelActiveScroll = false,
            clearHasNewBelow = false,
            scrollToEndNow = shouldFollowTail,
            scrollMode = scrollMode,
            rawDeltaPx = if (scrollMode == TranscriptFollowScrollMode.RAW_DELTA) distanceToEndPx else 0,
        )
    }
}

/** Outcome of evaluating side-chat scroll follow state after a scroll or content-height change. */
internal data class SideChatScrollAction(
    val nextFollowBottom: Boolean,
    val scrollToBottom: Boolean,
)

/**
 * Pure follow-bottom policy for `SideChatSheet`'s vertical `ScrollState`:
 * - Starts pinned to the latest turn (`followBottom = true`) so opening side chat lands at the
 *   bottom once content is measured (`maxValuePx != Int.MAX_VALUE`).
 * - Detaches when the reader scrolls up past [bottomTolerancePx] so incoming replies or new turns
 *   do not pull the reader away from earlier messages.
 * - Re-attaches when the reader scrolls back down within [followSlopPx] of the bottom, or resets
 *   to `true` once the side chat is cleared (`hasEntries = false`).
 */
internal fun resolveSideChatScrollAction(
    followBottom: Boolean,
    hasEntries: Boolean,
    userScroll: UserScrollDirection,
    isScrollInProgress: Boolean,
    scrollValuePx: Int,
    maxValuePx: Int,
    followSlopPx: Float,
    bottomTolerancePx: Int = ThreadScrollSettlePlan.BOTTOM_TOLERANCE_PX,
): SideChatScrollAction {
    if (!hasEntries) {
        return SideChatScrollAction(
            nextFollowBottom = true,
            scrollToBottom = false,
        )
    }
    if (maxValuePx == Int.MAX_VALUE || maxValuePx < 0) {
        return SideChatScrollAction(
            nextFollowBottom = followBottom,
            scrollToBottom = false,
        )
    }
    val distanceToEndPx = (maxValuePx - scrollValuePx).coerceAtLeast(0)
    val update = resolveTranscriptFollowAction(
        followBottom = followBottom,
        userScroll = userScroll,
        isScrollInProgress = isScrollInProgress,
        isLoadingOlderAnchorPending = false,
        distanceToEndPx = distanceToEndPx,
        followSlopPx = followSlopPx,
        bottomTolerancePx = bottomTolerancePx,
    )
    return SideChatScrollAction(
        nextFollowBottom = update.nextFollowBottom,
        scrollToBottom = update.scrollToEndNow,
    )
}

/**
 * Decides whether approaching the top of a transcript should automatically load an older page.
 *
 * When the list is taller than the viewport and the reader is still following the bottom,
 * auto-loading waits until the reader scrolls up (or taps "Load earlier messages"). When the
 * initial page is shorter than the viewport (!canScrollBackward), auto-loading populates older
 * history above the current reading anchor.
 */
internal fun shouldAutoLoadOlder(
    firstVisibleItemIndex: Int,
    canScrollBackward: Boolean,
    followBottom: Boolean,
    initialScrollDone: Boolean,
    hasOlder: Boolean,
): Boolean = initialScrollDone &&
    hasOlder &&
    firstVisibleItemIndex <= 1 &&
    (!followBottom || !canScrollBackward)

/** Snapshot of a visible transcript row before an older page is prepended. */
internal data class VisibleTranscriptRow(
    val key: String,
    val offsetPx: Int,
)

/** Target LazyColumn scroll position to keep the reader's visual reading anchor fixed. */
internal data class HistoryScrollAnchor(
    val lazyListIndex: Int,
    val scrollOffsetPx: Int,
)

/**
 * Resolves the scroll anchor after an older page is prepended above [visibleRows].
 *
 * Prefers a stable non-WorkGroup row (Entry, Changes, TurnFooter, WorkflowCard) because a
 * WorkGroup at the page boundary may absorb steps from the prepended page. If only WorkGroup rows
 * are currently visible, falls back to matching the WorkGroup that still contains its prior first
 * step id.
 */
internal fun resolveHistoryScrollAnchor(
    visibleRows: List<VisibleTranscriptRow>,
    newItems: List<SessionTimelineItem>,
    headerCount: Int,
): HistoryScrollAnchor? {
    for (row in visibleRows) {
        if (row.key.startsWith("work:")) continue
        val idx = newItems.indexOfFirst { it.stableKey == row.key }
        if (idx >= 0) {
            return HistoryScrollAnchor(
                lazyListIndex = idx + headerCount,
                scrollOffsetPx = -row.offsetPx,
            )
        }
    }
    for (row in visibleRows) {
        if (!row.key.startsWith("work:")) continue
        val oldFirstStepId = row.key.removePrefix("work:")
        val idx = newItems.indexOfFirst { item ->
            item is SessionTimelineItem.WorkGroup &&
                (item.stableKey == row.key || item.steps.any { it.id == oldFirstStepId })
        }
        if (idx >= 0) {
            return HistoryScrollAnchor(
                lazyListIndex = idx + headerCount,
                scrollOffsetPx = -row.offsetPx,
            )
        }
    }
    return null
}

/** Finds the LazyColumn index (including any top header offset) for a given thread [entryId]. */
internal fun findTranscriptIndexForEntry(
    items: List<SessionTimelineItem>,
    entryId: String,
    headerCount: Int,
): Int {
    val idx = items.indexOfFirst { timelineItemMatchesEntryId(it, entryId) }
    return if (idx >= 0) idx + headerCount else -1
}

/**
 * Computes the preserved match index when local fallback search results refresh (for example after
 * loading an older page while offline) without jumping the list viewport.
 */
internal fun resolveLocalFindRefreshIndex(
    previousMatchIds: List<String>,
    previousMatchIndex: Int,
    nextMatchIds: List<String>,
): Int {
    if (nextMatchIds.isEmpty()) return 0
    val currentId = previousMatchIds.getOrNull(previousMatchIndex) ?: return 0
    val preserved = nextMatchIds.indexOf(currentId)
    return if (preserved >= 0) preserved else previousMatchIndex.coerceIn(0, nextMatchIds.lastIndex)
}

/** How far the end of the list lies below its viewport, in pixels; far when its last row is off-screen. */
internal fun LazyListLayoutInfo.distanceToEnd(): Int {
    val last = visibleItemsInfo.lastOrNull() ?: return 0
    if (last.index < totalItemsCount - 1) return Int.MAX_VALUE
    return last.offset + last.size - (viewportEndOffset - afterContentPadding)
}

/** Captures tail geometry for [ThreadScrollSettlePlan]. */
internal fun LazyListState.tailMetrics(): ThreadScrollSettlePlan.TailMetrics {
    val info = layoutInfo
    val last = info.visibleItemsInfo.lastOrNull()
    return ThreadScrollSettlePlan.TailMetrics(
        totalItemCount = info.totalItemsCount,
        lastVisibleIndex = last?.index ?: -1,
        lastVisibleEndPx = if (last != null) last.offset + last.size else 0,
        viewportEndPx = info.viewportEndOffset - info.afterContentPadding,
    )
}

/**
 * Synchronously advances a bottom-latched [LazyListState] by [deltaPx] without acquiring the
 * scroll mutex or toggling `isScrollInProgress`, preventing multi-frame push-down/snap-up bounce
 * during streaming. Returns true if an asynchronous [scrollToEnd] fallback is still required.
 */
internal fun LazyListState.followTailDeltaSync(
    deltaPx: Int,
    bottomTolerancePx: Int = ThreadScrollSettlePlan.BOTTOM_TOLERANCE_PX,
): Boolean {
    if (deltaPx <= 0) return false
    dispatchRawDelta(deltaPx.toFloat())
    return layoutInfo.distanceToEnd() > bottomTolerancePx
}

/** Scrolls to the very end, below the top of a last row taller than the list. */
internal suspend fun LazyListState.scrollToEnd(animated: Boolean = false) {
    val last = layoutInfo.totalItemsCount - 1
    if (last < 0) return
    if (layoutInfo.visibleItemsInfo.lastOrNull()?.index != last) {
        if (animated) animateScrollToItem(last) else scrollToItem(last)
    }
    val gap = layoutInfo.distanceToEnd()
    if (gap in 1 until Int.MAX_VALUE) {
        if (animated) animateScrollBy(gap.toFloat()) else scrollBy(gap.toFloat())
    }
}

/**
 * Multi-pass jump-to-bottom settlement loop that survives late markdown/diagram re-measurement and
 * cancels cleanly on user scroll.
 */
internal suspend fun LazyListState.settleToBottom(
    readerScroll: ReaderScroll,
    animated: Boolean,
    onCancelled: () -> Unit,
) {
    scrollToEnd(animated = animated)
    var stablePasses = 0
    for (pass in 0 until ThreadScrollSettlePlan.MAX_SETTLE_PASSES) {
        delay(ThreadScrollSettlePlan.SETTLE_FRAME_DELAY_MS)
        val dragging = readerScroll.peekMoved()
        when (
            ThreadScrollSettlePlan.nextAction(
                metrics = tailMetrics(),
                userDragging = dragging,
                pass = pass,
                consecutiveStablePasses = stablePasses,
            )
        ) {
            ThreadScrollSettlePlan.Action.DONE -> break
            ThreadScrollSettlePlan.Action.CANCELLED -> {
                onCancelled()
                break
            }
            ThreadScrollSettlePlan.Action.VERIFY_STABLE -> {
                stablePasses += 1
            }
            ThreadScrollSettlePlan.Action.SCROLL_TO_TAIL -> {
                stablePasses = 0
                scrollToEnd(animated = false)
            }
        }
    }
}
