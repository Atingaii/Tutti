import Foundation
import KettuKit
import Testing

@Suite("BotDragState")
struct BotDragStateTests {
  @Test func longPressContextMenuReleaseNeverShowsPlaceholderAndClearsAfterGrace() {
    var state = BotDragState()

    // UIKit calls `.onDrag` speculatively during a long-press lift before a context menu opens.
    let (token, began) = state.begin(botId: "host-1/bot-0")
    #expect(state.visibleDraggingId == nil)
    #expect(state.dropTargetId == nil)
    #expect(state.canAcceptDrop)
    #expect(!began.didActivateDrag)
    #expect(!began.visualStateChanged)
    #expect(began.cleanup == .schedule(token: token, after: BotDragState.preparedTimeout))

    // Presenting the context menu pauses prepared expiration and keeps drag visuals clear.
    let menuShown = state.contextMenuDidAppear()
    #expect(state.visibleDraggingId == nil)
    #expect(menuShown.cleanup == .cancel)

    // Expiration must not run while the context menu is still presented.
    let ignoredWhileOpen = state.expire(token: token)
    #expect(state.sessionBotId == "host-1/bot-0")
    #expect(ignoredWhileOpen == BotDragState.Transition())

    // Dismissing the context menu without dragging schedules the short dismiss grace timer.
    let menuHidden = state.contextMenuDidDisappear()
    #expect(state.visibleDraggingId == nil)
    #expect(menuHidden.cleanup == .schedule(token: token, after: BotDragState.contextMenuDismissGrace))

    // Even if `NSItemProvider.deinit` never runs, the grace timer resets the session to `.idle`.
    let expired = state.expire(token: token)
    #expect(state.phase == .idle)
    #expect(state.visibleDraggingId == nil)
    #expect(!state.canAcceptDrop)
    #expect(expired.cleanup == .cancel)
  }

  @Test func contextMenuAppearingDuringActiveDragClearsPlaceholderAndPreservesPeekToDragHandoff() {
    var state = BotDragState()
    let (token, _) = state.begin(botId: "host-1/bot-0")
    let (moving, entered) = state.dropEnteredTile("host-1/bot-0")
    #expect(moving == "host-1/bot-0")
    #expect(entered.didActivateDrag)
    #expect(state.visibleDraggingId == "host-1/bot-0")

    // If a context menu presents, immediately clear the translucent dashed placeholder.
    let menuShown = state.contextMenuDidAppear()
    #expect(state.visibleDraggingId == nil)
    #expect(state.dropTargetId == nil)
    #expect(state.canAcceptDrop)
    #expect(menuShown.visualStateChanged)
    #expect(menuShown.cleanup == .cancel)

    // User begins dragging out of the peek: menu dismisses and drop enters a neighbor tile.
    let menuHidden = state.contextMenuDidDisappear()
    #expect(menuHidden.cleanup == .schedule(token: token, after: BotDragState.contextMenuDismissGrace))

    let (handoffMoving, handoff) = state.dropEnteredTile("host-1/bot-1")
    #expect(handoffMoving == "host-1/bot-0")
    #expect(handoff.didActivateDrag)
    #expect(handoff.cleanup == .cancel)
    #expect(state.visibleDraggingId == "host-1/bot-0")
    #expect(state.dropTargetId == "host-1/bot-1")

    // A stale dismiss-grace tick must not clear the newly active in-strip drag.
    _ = state.expire(token: token)
    #expect(state.visibleDraggingId == "host-1/bot-0")
  }

  @Test func abortedLongPressWithoutContextMenuOrDropExpiresCleanly() {
    var state = BotDragState()
    let (token, began) = state.begin(botId: "host-1/bot-0")
    #expect(state.visibleDraggingId == nil)
    #expect(began.cleanup == .schedule(token: token, after: BotDragState.preparedTimeout))

    let expired = state.expire(token: token)
    #expect(state.phase == .idle)
    #expect(!state.canAcceptDrop)
    #expect(expired.cleanup == .cancel)
  }

  @Test func activeDragReordersWithSwapCooldownAndClearsOnPerformDrop() {
    var state = BotDragState()
    _ = state.begin(botId: "host-1/bot-0")

    // Entering the source tile activates the drag without setting dropTargetId to itself.
    let (selfMoving, selfEnter) = state.dropEnteredTile("host-1/bot-0")
    #expect(selfMoving == "host-1/bot-0")
    #expect(selfEnter.didActivateDrag)
    #expect(selfEnter.visualStateChanged)
    #expect(state.visibleDraggingId == "host-1/bot-0")
    #expect(state.dropTargetId == nil)

    // Entering a neighbor highlights it and enforces the anti-jitter swap cooldown.
    let (moving, neighborEnter) = state.dropEnteredTile("host-1/bot-1")
    #expect(moving == "host-1/bot-0")
    #expect(!neighborEnter.didActivateDrag)
    #expect(neighborEnter.visualStateChanged)
    #expect(state.dropTargetId == "host-1/bot-1")

    let selfSwap = state.recordSwap(to: "host-1/bot-0", now: 10.0)
    let firstSwap = state.recordSwap(to: "host-1/bot-1", now: 10.0)
    let cooledSwap = state.recordSwap(to: "host-1/bot-1", now: 10.08)
    let afterCooldown = state.recordSwap(to: "host-1/bot-1", now: 10.20)
    #expect(!selfSwap)
    #expect(firstSwap)
    #expect(!cooledSwap)
    #expect(afterCooldown)

    // Dropping completes the drag and clears all visual state.
    let (handled, dropped) = state.performDrop()
    #expect(handled)
    #expect(dropped.visualStateChanged)
    #expect(dropped.cleanup == .cancel)
    #expect(state.phase == .idle)
    #expect(state.visibleDraggingId == nil)
    #expect(state.dropTargetId == nil)

    let (secondDrop, _) = state.performDrop()
    #expect(!secondDrop)
  }

  @Test func outOfOrderTileAndContainerExitsStayActiveUntilAllTargetsExitThenExpireOutsideStrip() {
    var state = BotDragState()
    let (token, _) = state.begin(botId: "host-1/bot-0")

    _ = state.dropEnteredTile("host-1/bot-0")
    _ = state.dropEnteredTile("host-1/bot-1")

    // Out-of-order exit from tile 0 while tile 1 is already entered must NOT start outside timer.
    let exitedOldTile = state.dropExitedTile("host-1/bot-0")
    #expect(state.isInsideStrip)
    #expect(state.dropTargetId == "host-1/bot-1")
    #expect(exitedOldTile.cleanup == .unchanged)

    // Moving from tile 1 into the strip container gap keeps the drag inside the strip.
    _ = state.dropEnteredContainer()
    let exitedTile1 = state.dropExitedTile("host-1/bot-1")
    #expect(state.isInsideStrip)
    #expect(state.dropTargetId == nil)
    #expect(exitedTile1.visualStateChanged)
    #expect(exitedTile1.cleanup == .unchanged)

    // Exiting the container leaves no active targets and schedules outside-strip expiration.
    let exitedContainer = state.dropExitedContainer()
    #expect(!state.isInsideStrip)
    #expect(exitedContainer.cleanup == .schedule(token: token, after: BotDragState.outsideStripTimeout))

    // Re-entering a tile before the timeout cancels expiration and resumes normal dragging.
    let (accepted, reentered) = state.dropUpdatedTile("host-1/bot-2")
    #expect(accepted)
    #expect(state.isInsideStrip)
    #expect(state.dropTargetId == "host-1/bot-2")
    #expect(reentered.cleanup == .cancel)

    // Holding stationary inside the strip ignores any late timer tick.
    _ = state.expire(token: token)
    #expect(state.visibleDraggingId == "host-1/bot-0")

    // Dragging straight off a tile without passing through the container also schedules expiration.
    let exitedDirectly = state.dropExitedTile("host-1/bot-2")
    #expect(!state.isInsideStrip)
    #expect(exitedDirectly.cleanup == .schedule(token: token, after: BotDragState.outsideStripTimeout))

    // Dropping or cancelling outside the strip clears the drag placeholder even without `deinit`.
    let expired = state.expire(token: token)
    #expect(state.phase == .idle)
    #expect(state.visibleDraggingId == nil)
    #expect(expired.visualStateChanged)
    #expect(expired.cleanup == .cancel)
  }

  @Test func delayedProviderDeinitFromEarlierDragDoesNotCancelNewerDragOfSameBot() {
    var state = BotDragState()
    let (token1, _) = state.begin(botId: "host-1/bot-0")

    // A second drag for the exact same Bot begins before the first NSItemProvider deallocates.
    let (token2, _) = state.begin(botId: "host-1/bot-0")
    #expect(token2 != token1)
    _ = state.dropEnteredTile("host-1/bot-0")
    #expect(state.visibleDraggingId == "host-1/bot-0")

    // Late `deinit` and timer expiration for token1 must be ignored.
    let staleDeinit = state.providerDidDeallocate(token: token1)
    let staleExpire = state.expire(token: token1)
    #expect(staleDeinit == BotDragState.Transition())
    #expect(staleExpire == BotDragState.Transition())
    #expect(state.visibleDraggingId == "host-1/bot-0")
    #expect(state.activeToken == token2)

    // Matching token2 deallocation cleanly ends the active drag.
    let matchingDeinit = state.providerDidDeallocate(token: token2)
    #expect(state.phase == .idle)
    #expect(state.visibleDraggingId == nil)
    #expect(matchingDeinit.visualStateChanged)
    #expect(matchingDeinit.cleanup == .cancel)
  }

  @Test func scenePhaseLeavingActiveImmediatelyClearsPreparedAndActiveDrag() {
    var state = BotDragState()
    _ = state.begin(botId: "host-1/bot-0")

    let clearedPrepared = state.scenePhaseChanged(isActive: false)
    #expect(state.phase == .idle)
    #expect(clearedPrepared.cleanup == .cancel)

    _ = state.begin(botId: "host-1/bot-0")
    _ = state.dropEnteredTile("host-1/bot-1")
    #expect(state.visibleDraggingId == "host-1/bot-0")

    // Staying active preserves the drag.
    let stillActive = state.scenePhaseChanged(isActive: true)
    #expect(state.visibleDraggingId == "host-1/bot-0")
    #expect(stillActive == BotDragState.Transition())

    // Moving to `.inactive` or `.background` immediately resets drag visuals.
    let backgrounded = state.scenePhaseChanged(isActive: false)
    #expect(state.phase == .idle)
    #expect(state.visibleDraggingId == nil)
    #expect(state.dropTargetId == nil)
    #expect(backgrounded.visualStateChanged)
    #expect(backgrounded.cleanup == .cancel)
  }

  @Test func reconcileVisibleBotsPreservesOrderSwapsAndClearsInvalidTargetsOrDraggedBot() {
    var state = BotDragState()
    let (token, _) = state.begin(botId: "host-1/bot-0")
    _ = state.dropEnteredTile("host-1/bot-1")

    // Reordering the exact same set of Bots during live drag must keep the drag active.
    let reordered = state.reconcileVisibleBots(["host-1/bot-1", "host-1/bot-0", "host-1/bot-2"])
    #expect(state.visibleDraggingId == "host-1/bot-0")
    #expect(state.dropTargetId == "host-1/bot-1")
    #expect(reordered == BotDragState.Transition())

    // Removing the highlighted drop target clears `dropTargetId` and schedules outside cleanup
    // because no entered tiles remain.
    let targetRemoved = state.reconcileVisibleBots(["host-1/bot-0", "host-1/bot-2"])
    #expect(state.visibleDraggingId == "host-1/bot-0")
    #expect(state.dropTargetId == nil)
    #expect(targetRemoved.visualStateChanged)
    #expect(targetRemoved.cleanup == .schedule(token: token, after: BotDragState.outsideStripTimeout))

    // Removing the dragged Bot itself ends the drag immediately.
    let draggedRemoved = state.reconcileVisibleBots(["host-1/bot-2", "host-1/bot-3"])
    #expect(state.phase == .idle)
    #expect(draggedRemoved.visualStateChanged)
    #expect(draggedRemoved.cleanup == .cancel)

    // Shrinking the strip to a single Bot (disabling drag-to-reorder) also ends the drag.
    _ = state.begin(botId: "host-1/bot-0")
    _ = state.dropEnteredTile("host-1/bot-0")
    let singleBot = state.reconcileVisibleBots(["host-1/bot-0"])
    #expect(state.phase == .idle)
    #expect(singleBot.visualStateChanged)
    #expect(singleBot.cleanup == .cancel)
  }

  @Test func scrollClearsPreparedOrOutsideDragWithoutInterruptingInStripDrag() {
    var state = BotDragState()
    _ = state.begin(botId: "host-1/bot-0")
    let clearedPrepared = state.scrollDidBegin()
    #expect(state.phase == .idle)
    #expect(clearedPrepared.cleanup == .cancel)

    // Active drag inside the strip survives edge auto-scrolling.
    _ = state.begin(botId: "host-1/bot-0")
    _ = state.dropEnteredTile("host-1/bot-0")
    let inStripScroll = state.scrollDidBegin()
    #expect(state.visibleDraggingId == "host-1/bot-0")
    #expect(inStripScroll == BotDragState.Transition())

    // Once outside the strip, user scrolling clears the drag immediately.
    _ = state.dropExitedTile("host-1/bot-0")
    let outsideScroll = state.scrollDidBegin()
    #expect(state.phase == .idle)
    #expect(outsideScroll.visualStateChanged)
    #expect(outsideScroll.cleanup == .cancel)
  }

  @Test func dragSessionLifecycleActivationAndExplicitEnd() {
    var state = BotDragState()
    _ = state.begin(botId: "host-1/bot-0")

    let activated = state.markSessionActive()
    #expect(activated.didActivateDrag)
    #expect(activated.visualStateChanged)
    #expect(activated.cleanup == .cancel)
    #expect(state.visibleDraggingId == "host-1/bot-0")

    // Repeated activation updates are no-ops.
    let repeatActive = state.markSessionActive()
    #expect(repeatActive == BotDragState.Transition())

    // Explicit drag session end (e.g. `.ending`/`.ended`, tap, collapse, disappear) resets to `.idle`.
    let ended = state.end()
    #expect(state.phase == .idle)
    #expect(state.visibleDraggingId == nil)
    #expect(ended.visualStateChanged)
    #expect(ended.cleanup == .cancel)
  }
}
