package cn.sparkon.tutti.ui.session

import androidx.compose.animation.core.animateFloatAsState
import androidx.compose.animation.core.tween
import androidx.compose.foundation.gestures.animateScrollBy
import androidx.compose.foundation.gestures.scrollBy
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.lazy.LazyListLayoutInfo
import androidx.compose.foundation.lazy.LazyListState
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.drawWithContent
import androidx.compose.ui.geometry.CornerRadius
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.unit.dp
import kotlinx.coroutines.delay
import cn.sparkon.tutti.app.RequestAnswerer
import cn.sparkon.tutti.app.answerKey
import cn.sparkon.tutti.theme.Palette
import cn.sparkon.tutti.ui.common.AnswerPauseScope
import cn.sparkon.tutti.ui.common.AnswerPauseView
import cn.sparkon.tutti.ui.common.AnswerableItem
import cn.sparkon.tutti.ui.common.dropsPausedTaps
import sh.kettu.kit.model.ThreadRequest
import sh.kettu.kit.model.ThreadScrollSettlePlan

internal const val DEFAULT_WAITING_EDGE_TOLERANCE_PX: Int = 24
internal const val WAITING_CARD_HIGHLIGHT_DURATION_MS: Long = 1300L

/** Target resolved for jumping to the first unresolved waiting card in a session timeline. */
internal data class WaitingCardJumpTarget(
    val request: ThreadRequest,
    val entryId: String,
    val timelineIndex: Int,
    val lazyListIndex: Int,
)

/** Direction displayed on the floating waiting confirmation pill. */
internal enum class WaitingPillDirection {
    BELOW,
    ABOVE,
}

/** Position of a waiting card relative to the usable transcript viewport above the bottom tray. */
internal enum class WaitingCardViewportPosition {
    ABOVE,
    VISIBLE,
    BELOW,
}

/** Pure layout snapshot of a visible LazyColumn item for viewport position calculation. */
internal data class VisibleTimelineItemBounds(
    val index: Int,
    val offsetPx: Int,
    val sizePx: Int,
)

/** Floating jump control resolved for the bottom overlay of a session transcript. */
internal sealed interface ThreadJumpControl {
    data object Hidden : ThreadJumpControl

    data class WaitingPill(
        val target: WaitingCardJumpTarget?,
        val direction: WaitingPillDirection,
    ) : ThreadJumpControl

    data class ScrollToLatest(
        val state: JumpButtonState,
    ) : ThreadJumpControl
}

/** Returns true when [item] represents or contains [entryId]. */
internal fun timelineItemMatchesEntryId(
    item: SessionTimelineItem,
    entryId: String,
): Boolean = when (item) {
    is SessionTimelineItem.Entry -> item.entry.id == entryId
    is SessionTimelineItem.WorkGroup -> item.steps.any { it.id == entryId }
    is SessionTimelineItem.WorkflowCard -> item.suggestion.id == entryId
    is SessionTimelineItem.Changes -> item.id == entryId
    is SessionTimelineItem.TurnFooter -> item.id == entryId || item.reply.id == entryId
}

/** The waiting cards of a session as the page that can answer them sees them. */
internal fun answerableCards(
    requests: List<ThreadRequest>,
    answers: RequestAnswerer,
    sessionId: String,
): List<AnswerableItem> = requests.map { request ->
    AnswerableItem(request.answerKey) { answers.answeredHere(sessionId, request) }
}

/**
 * Finds the first unresolved waiting card in [items] matching desktop's `firstWaiting` order:
 * thread entries in transcript order come before trailing workflow suggestions, and resolved
 * cards (absent from [pendingRequests]) are skipped.
 *
 * Returns `null` when [pendingRequests] is empty or none of the pending requests currently have
 * a row in [items].
 */
internal fun findFirstWaitingCardTarget(
    items: List<SessionTimelineItem>,
    pendingRequests: List<ThreadRequest>,
    headerCount: Int = 0,
): WaitingCardJumpTarget? {
    if (items.isEmpty() || pendingRequests.isEmpty()) return null
    val safeHeaderCount = headerCount.coerceAtLeast(0)
    val pendingById = LinkedHashMap<String, ThreadRequest>(pendingRequests.size)
    for (request in pendingRequests) {
        pendingById.putIfAbsent(request.id, request)
    }
    for (timelineIndex in items.indices) {
        val matched = when (val item = items[timelineIndex]) {
            is SessionTimelineItem.Entry -> pendingById[item.entry.id]
            is SessionTimelineItem.WorkGroup -> item.steps.firstNotNullOfOrNull { pendingById[it.id] }
            is SessionTimelineItem.WorkflowCard -> pendingById[item.suggestion.id]
            is SessionTimelineItem.Changes,
            is SessionTimelineItem.TurnFooter,
            -> null
        }
        if (matched != null) {
            return WaitingCardJumpTarget(
                request = matched,
                entryId = matched.id,
                timelineIndex = timelineIndex,
                lazyListIndex = timelineIndex + safeHeaderCount,
            )
        }
    }
    return null
}

/**
 * Classifies where [targetLazyIndex] sits relative to the usable transcript viewport `[0, visibleBottomPx]`,
 * accounting for bottom `contentPadding` (items hidden behind the translucent composer/dock) and
 * over-tall cards whose height exceeds the viewport.
 */
internal fun resolveWaitingCardViewportPosition(
    targetLazyIndex: Int,
    visibleItems: List<VisibleTimelineItemBounds>,
    visibleBottomPx: Int,
    edgeTolerancePx: Int = DEFAULT_WAITING_EDGE_TOLERANCE_PX,
): WaitingCardViewportPosition? {
    if (targetLazyIndex < 0 || visibleItems.isEmpty() || visibleBottomPx <= 0) return null
    val measured = visibleItems.firstOrNull { it.index == targetLazyIndex }
    if (measured == null) {
        val firstIdx = visibleItems.first().index
        val lastIdx = visibleItems.last().index
        return when {
            targetLazyIndex < firstIdx -> WaitingCardViewportPosition.ABOVE
            targetLazyIndex > lastIdx -> WaitingCardViewportPosition.BELOW
            else -> WaitingCardViewportPosition.BELOW
        }
    }

    val top = measured.offsetPx
    val size = measured.sizePx
    if (size <= 0) return WaitingCardViewportPosition.VISIBLE
    val bottom = top + size
    if (bottom <= edgeTolerancePx) return WaitingCardViewportPosition.ABOVE
    if (top >= visibleBottomPx - edgeTolerancePx) return WaitingCardViewportPosition.BELOW

    val visibleTop = maxOf(top, 0)
    val visibleBottom = minOf(bottom, visibleBottomPx)
    val visibleHeight = (visibleBottom - visibleTop).coerceAtLeast(0)

    return if (size <= visibleBottomPx) {
        when {
            bottom > visibleBottomPx + edgeTolerancePx -> WaitingCardViewportPosition.BELOW
            top < -edgeTolerancePx && visibleHeight < size / 2 -> WaitingCardViewportPosition.ABOVE
            else -> WaitingCardViewportPosition.VISIBLE
        }
    } else {
        when {
            visibleHeight >= visibleBottomPx / 2 -> WaitingCardViewportPosition.VISIBLE
            top > 0 -> WaitingCardViewportPosition.BELOW
            else -> WaitingCardViewportPosition.ABOVE
        }
    }
}

/**
 * Computes any additional downward scroll delta (in px) needed after `scrollToItem(targetIndex)`
 * so the bottom of the target waiting card (where its action buttons sit) is clearly visible
 * above the bottom composer/dock padding, including on tall multi-question cards.
 */
internal fun computeWaitingCardRevealDeltaPx(
    itemOffsetPx: Int,
    itemSizePx: Int,
    visibleBottomPx: Int,
): Int {
    if (visibleBottomPx <= 0 || itemSizePx <= 0) return 0
    val overflow = (itemOffsetPx + itemSizePx) - visibleBottomPx
    return if (overflow > 0) overflow else 0
}

/**
 * Resolves whether the floating bottom control should hide, show the orange waiting confirmation
 * pill pointing to [firstWaitingTarget], or show the standard scroll-to-latest button.
 */
internal fun resolveThreadJumpControl(
    hasTimelineItems: Boolean,
    isNearBottom: Boolean,
    replyInsteadMode: Boolean,
    hasPendingRequests: Boolean,
    firstWaitingTarget: WaitingCardJumpTarget?,
    targetViewportPosition: WaitingCardViewportPosition?,
    isFirstWaitingDockedAtBottom: Boolean,
    lastTurnFailed: Boolean,
    isRunning: Boolean,
    hasNewBelow: Boolean,
): ThreadJumpControl {
    if (!hasTimelineItems) return ThreadJumpControl.Hidden

    if (hasPendingRequests && !replyInsteadMode) {
        if (firstWaitingTarget != null) {
            val pos = targetViewportPosition ?: if (isNearBottom) {
                WaitingCardViewportPosition.VISIBLE
            } else {
                WaitingCardViewportPosition.BELOW
            }
            when (pos) {
                WaitingCardViewportPosition.BELOW -> {
                    if (!isNearBottom || !isFirstWaitingDockedAtBottom) {
                        return ThreadJumpControl.WaitingPill(
                            target = firstWaitingTarget,
                            direction = WaitingPillDirection.BELOW,
                        )
                    }
                    return ThreadJumpControl.Hidden
                }
                WaitingCardViewportPosition.ABOVE -> {
                    if (!isNearBottom || !isFirstWaitingDockedAtBottom) {
                        return ThreadJumpControl.WaitingPill(
                            target = firstWaitingTarget,
                            direction = WaitingPillDirection.ABOVE,
                        )
                    }
                    return ThreadJumpControl.Hidden
                }
                WaitingCardViewportPosition.VISIBLE -> {
                    return if (!isNearBottom) {
                        ThreadJumpControl.ScrollToLatest(
                            state = resolveJumpButtonState(
                                hasPendingRequests = false,
                                lastTurnFailed = lastTurnFailed,
                                isRunning = isRunning,
                                hasNewBelow = hasNewBelow,
                            ),
                        )
                    } else {
                        ThreadJumpControl.Hidden
                    }
                }
            }
        } else if (!isNearBottom) {
            return ThreadJumpControl.WaitingPill(
                target = null,
                direction = WaitingPillDirection.BELOW,
            )
        }
    }

    if (isNearBottom) return ThreadJumpControl.Hidden

    return ThreadJumpControl.ScrollToLatest(
        state = resolveJumpButtonState(
            hasPendingRequests = hasPendingRequests,
            lastTurnFailed = lastTurnFailed,
            isRunning = isRunning,
            hasNewBelow = hasNewBelow,
        ),
    )
}

/** Resolves the viewport position of [targetLazyIndex] from live Compose [LazyListLayoutInfo]. */
internal fun LazyListLayoutInfo.waitingCardViewportPosition(
    targetLazyIndex: Int,
    edgeTolerancePx: Int = DEFAULT_WAITING_EDGE_TOLERANCE_PX,
): WaitingCardViewportPosition? {
    val visibleBottomPx = (viewportEndOffset - afterContentPadding).coerceAtLeast(0)
    if (visibleBottomPx <= 0 || visibleItemsInfo.isEmpty()) return null
    val bounds = visibleItemsInfo.map { info ->
        VisibleTimelineItemBounds(
            index = info.index,
            offsetPx = info.offset,
            sizePx = info.size,
        )
    }
    return resolveWaitingCardViewportPosition(
        targetLazyIndex = targetLazyIndex,
        visibleItems = bounds,
        visibleBottomPx = visibleBottomPx,
        edgeTolerancePx = edgeTolerancePx,
    )
}

/**
 * Scrolls the transcript `LazyColumn` directly to [targetIndex] and nudges down if needed so the
 * card's bottom action buttons sit cleanly above `afterContentPadding` (composer / RequestDock).
 * Cancels cleanly if the user starts dragging.
 */
internal suspend fun LazyListState.scrollToWaitingCard(
    targetIndex: Int,
    readerScroll: ReaderScroll,
    animated: Boolean = true,
) {
    val total = layoutInfo.totalItemsCount
    if (targetIndex < 0 || (total > 0 && targetIndex >= total)) return
    if (animated) {
        animateScrollToItem(targetIndex)
    } else {
        scrollToItem(targetIndex)
    }
    repeat(2) { pass ->
        if (pass > 0) delay(ThreadScrollSettlePlan.SETTLE_FRAME_DELAY_MS)
        if (readerScroll.peekMoved()) return
        val info = layoutInfo
        val measured = info.visibleItemsInfo.firstOrNull { it.index == targetIndex } ?: return
        val visibleBottomPx = (info.viewportEndOffset - info.afterContentPadding).coerceAtLeast(0)
        val revealDelta = computeWaitingCardRevealDeltaPx(
            itemOffsetPx = measured.offset,
            itemSizePx = measured.size,
            visibleBottomPx = visibleBottomPx,
        )
        if (revealDelta <= 0) return@repeat
        if (animated && pass == 0) {
            animateScrollBy(revealDelta.toFloat())
        } else {
            scrollBy(revealDelta.toFloat())
        }
    }
}

/**
 * Subtle orange pulse ring drawn around a timeline row briefly after jumping to a waiting card.
 * Always wraps the row in the same Box node so toggling [highlighted] never remounts stateful cards.
 */
@Composable
internal fun WaitingCardHighlightFrame(
    highlighted: Boolean,
    modifier: Modifier = Modifier,
    /** Set while the card waits for an answer. */
    pauseView: AnswerPauseView? = null,
    content: @Composable () -> Unit,
) {
    val colors = Palette.colors
    val alpha by animateFloatAsState(
        targetValue = if (highlighted) 1f else 0f,
        animationSpec = tween(durationMillis = if (highlighted) 180 else 420),
        label = "waitingCardHighlight",
    )
    Box(
        modifier = modifier
            .fillMaxWidth()
            .dropsPausedTaps(pauseView?.pause)
            .drawWithContent {
                drawContent()
                if (alpha > 0.005f) {
                    val insetX = 12.dp.toPx()
                    val insetY = 2.dp.toPx()
                    val radius = 18.dp.toPx()
                    val topLeft = Offset(insetX, insetY)
                    val rectSize = Size(
                        width = (size.width - insetX * 2f).coerceAtLeast(0f),
                        height = (size.height - insetY * 2f).coerceAtLeast(0f),
                    )
                    val corner = CornerRadius(radius, radius)
                    drawRoundRect(
                        color = colors.attTint.copy(alpha = colors.attTint.alpha * 0.7f * alpha),
                        topLeft = topLeft,
                        size = rectSize,
                        cornerRadius = corner,
                    )
                    drawRoundRect(
                        color = colors.fox.copy(alpha = 0.75f * alpha),
                        topLeft = topLeft,
                        size = rectSize,
                        cornerRadius = corner,
                        style = Stroke(width = 1.5.dp.toPx()),
                    )
                }
            },
    ) {
        AnswerPauseScope(pauseView, content)
    }
}
