import Foundation

/// Pure state machine governing horizontal Bot strip drag-and-drop lifecycles.
///
/// Separates `.prepared` (UIKit requested an `NSItemProvider` during a long-press that may resolve
/// into a context menu rather than a drag) from `.active` (a live drag session is confirmed via
/// drop-target engagement or drag-session phase updates). This ensures long-press menu dismissal,
/// drag cancellation outside the strip, scene interruptions, or delayed `NSItemProvider.deinit`
/// never leave a translucent drag placeholder stuck on a Bot card.
public struct BotDragState: Equatable, Sendable {
  /// Monotonic token assigned to each drag attempt so late `NSItemProvider.deinit` callbacks or
  /// expired timers from earlier drags cannot tear down a newer session.
  public typealias Token = UInt64

  /// Minimum interval between consecutive live swaps to the same target tile (anti-jitter).
  public static let swapCooldown: TimeInterval = 0.16

  /// Bounded lifetime for an unengaged `.prepared` drag without an open context menu.
  public static let preparedTimeout: TimeInterval = 1.2

  /// Short grace window after a context menu dismisses while still `.prepared`, allowing UIKit's
  /// peek-to-drag handoff to engage while promptly clearing abandoned long-presses.
  public static let contextMenuDismissGrace: TimeInterval = 0.35

  /// Bounded grace window after an `.active` drag exits all Bot strip drop targets before
  /// resetting to `.idle` when UIKit cancels or drops outside without notifying the strip.
  public static let outsideStripTimeout: TimeInterval = 0.8

  /// Current drag lifecycle phase.
  public enum Phase: Equatable, Sendable {
    case idle
    /// `.onDrag` created an item provider, awaiting confirmation that a real drag began.
    case prepared(botId: String, token: Token, contextMenuPresented: Bool)
    /// A live drag session is actively in progress.
    case active(
      botId: String,
      token: Token,
      dropTargetId: String?,
      enteredTileIds: Set<String>,
      insideContainer: Bool
    )
  }

  /// Cleanup timer instruction emitted by a state transition.
  public enum CleanupAction: Equatable, Sendable {
    /// Leave any currently scheduled cleanup timer untouched.
    case unchanged
    /// Cancel any currently scheduled cleanup timer.
    case cancel
    /// Replace any cleanup timer with a new expiration for `token` after `delay` seconds.
    case schedule(token: Token, after: TimeInterval)
  }

  /// Side effects emitted by a state transition.
  public struct Transition: Equatable, Sendable {
    /// True when the drag just transitioned from `.prepared` into `.active`.
    public var didActivateDrag: Bool
    /// True when either `visibleDraggingId` or `dropTargetId` changed.
    public var visualStateChanged: Bool
    /// Cleanup timer instruction for the host controller.
    public var cleanup: CleanupAction

    public init(
      didActivateDrag: Bool = false,
      visualStateChanged: Bool = false,
      cleanup: CleanupAction = .unchanged
    ) {
      self.didActivateDrag = didActivateDrag
      self.visualStateChanged = visualStateChanged
      self.cleanup = cleanup
    }
  }

  public private(set) var phase: Phase = .idle
  private var nextToken: Token = 1
  private var lastSwapTargetId: String?
  private var lastSwapTime: TimeInterval = 0

  public init() {}

  /// Bot ID that should render the translucent dashed drag placeholder.
  ///
  /// Returns `nil` in `.idle` and `.prepared` so long-pressing to open a context menu never shows
  /// or strands a drag placeholder.
  public var visibleDraggingId: String? {
    if case .active(let botId, _, _, _, _) = phase {
      return botId
    }
    return nil
  }

  /// Currently highlighted target Bot ID during an active drag (never equal to `visibleDraggingId`).
  public var dropTargetId: String? {
    if case .active(let botId, _, let targetId?, _, _) = phase, targetId != botId {
      return targetId
    }
    return nil
  }

  /// Bot ID tracked by either a `.prepared` or `.active` drag session.
  public var sessionBotId: String? {
    switch phase {
    case .idle:
      nil
    case .prepared(let botId, _, _), .active(let botId, _, _, _, _):
      botId
    }
  }

  /// Monotonic token of the current `.prepared` or `.active` drag session, if any.
  public var activeToken: Token? {
    switch phase {
    case .idle:
      nil
    case .prepared(_, let token, _), .active(_, let token, _, _, _):
      token
    }
  }

  /// Whether a local Bot drag (prepared or active) can be accepted by strip drop targets.
  public var canAcceptDrop: Bool {
    sessionBotId != nil
  }

  /// Whether an active drag is currently inside at least one tile or the strip container.
  public var isInsideStrip: Bool {
    if case .active(_, _, _, let enteredTileIds, let insideContainer) = phase {
      return insideContainer || !enteredTileIds.isEmpty
    }
    return false
  }

  /// Records that `.onDrag` requested an item provider for `botId`.
  public mutating func begin(botId: String) -> (token: Token, transition: Transition) {
    let previousVisual = (visibleDraggingId, dropTargetId)
    let token = allocateToken()
    phase = .prepared(botId: botId, token: token, contextMenuPresented: false)
    lastSwapTargetId = nil
    lastSwapTime = 0
    let visualChanged = previousVisual != (visibleDraggingId, dropTargetId)
    return (
      token,
      Transition(
        didActivateDrag: false,
        visualStateChanged: visualChanged,
        cleanup: .schedule(token: token, after: Self.preparedTimeout)
      )
    )
  }

  /// Confirms that the drag session transitioned to an active drag (e.g. from `onDragSessionUpdated`).
  @discardableResult
  public mutating func markSessionActive() -> Transition {
    guard case .prepared(let botId, let token, _) = phase else {
      return Transition()
    }
    phase = .active(
      botId: botId,
      token: token,
      dropTargetId: nil,
      enteredTileIds: [],
      insideContainer: false
    )
    return Transition(didActivateDrag: true, visualStateChanged: true, cleanup: .cancel)
  }

  /// Records a drop entering `targetId`, promoting `.prepared` to `.active` and returning the
  /// moving Bot ID when a local Bot drag is underway.
  public mutating func dropEnteredTile(_ targetId: String) -> (movingBotId: String?, transition: Transition) {
    switch phase {
    case .idle:
      return (nil, Transition())
    case .prepared(let botId, let token, _):
      let nextTarget = targetId == botId ? nil : targetId
      phase = .active(
        botId: botId,
        token: token,
        dropTargetId: nextTarget,
        enteredTileIds: [targetId],
        insideContainer: false
      )
      return (botId, Transition(didActivateDrag: true, visualStateChanged: true, cleanup: .cancel))
    case .active(let botId, let token, let oldTarget, var enteredTileIds, let insideContainer):
      let wasInside = insideContainer || !enteredTileIds.isEmpty
      let nextTarget = targetId == botId ? nil : targetId
      enteredTileIds.insert(targetId)
      phase = .active(
        botId: botId,
        token: token,
        dropTargetId: nextTarget,
        enteredTileIds: enteredTileIds,
        insideContainer: insideContainer
      )
      return (
        botId,
        Transition(
          didActivateDrag: false,
          visualStateChanged: oldTarget != nextTarget,
          cleanup: wasInside ? .unchanged : .cancel
        )
      )
    }
  }

  /// Records a drop updating over `targetId`. Returns `true` when the drop should be accepted as `.move`.
  public mutating func dropUpdatedTile(_ targetId: String) -> (accepted: Bool, transition: Transition) {
    switch phase {
    case .idle:
      return (false, Transition())
    case .prepared(let botId, let token, _):
      let nextTarget = targetId == botId ? nil : targetId
      phase = .active(
        botId: botId,
        token: token,
        dropTargetId: nextTarget,
        enteredTileIds: [targetId],
        insideContainer: false
      )
      return (true, Transition(didActivateDrag: true, visualStateChanged: true, cleanup: .cancel))
    case .active(let botId, let token, let oldTarget, var enteredTileIds, let insideContainer):
      let wasInside = insideContainer || !enteredTileIds.isEmpty
      let nextTarget = targetId == botId ? nil : targetId
      let inserted = enteredTileIds.insert(targetId).inserted
      let targetChanged = oldTarget != nextTarget
      if inserted || targetChanged {
        phase = .active(
          botId: botId,
          token: token,
          dropTargetId: nextTarget,
          enteredTileIds: enteredTileIds,
          insideContainer: insideContainer
        )
      }
      return (
        true,
        Transition(
          didActivateDrag: false,
          visualStateChanged: targetChanged,
          cleanup: wasInside ? .unchanged : .cancel
        )
      )
    }
  }

  /// Records a drop exiting `targetId`, scheduling bounded outside-strip cleanup once all tile and
  /// container drop targets have been exited.
  @discardableResult
  public mutating func dropExitedTile(_ targetId: String) -> Transition {
    guard case .active(let botId, let token, let oldTarget, var enteredTileIds, let insideContainer) = phase else {
      return Transition()
    }
    let removed = enteredTileIds.remove(targetId) != nil
    let nextTarget = oldTarget == targetId ? nil : oldTarget
    let targetChanged = nextTarget != oldTarget
    if removed || targetChanged {
      phase = .active(
        botId: botId,
        token: token,
        dropTargetId: nextTarget,
        enteredTileIds: enteredTileIds,
        insideContainer: insideContainer
      )
    }
    let isNowOutside = !insideContainer && enteredTileIds.isEmpty
    return Transition(
      didActivateDrag: false,
      visualStateChanged: targetChanged,
      cleanup: isNowOutside ? .schedule(token: token, after: Self.outsideStripTimeout) : .unchanged
    )
  }

  /// Records a drop entering the strip container (inter-tile gaps and padding).
  @discardableResult
  public mutating func dropEnteredContainer() -> Transition {
    switch phase {
    case .idle:
      return Transition()
    case .prepared(let botId, let token, _):
      phase = .active(
        botId: botId,
        token: token,
        dropTargetId: nil,
        enteredTileIds: [],
        insideContainer: true
      )
      return Transition(didActivateDrag: true, visualStateChanged: true, cleanup: .cancel)
    case .active(let botId, let token, let dropTargetId, let enteredTileIds, let insideContainer):
      let wasInside = insideContainer || !enteredTileIds.isEmpty
      if !insideContainer {
        phase = .active(
          botId: botId,
          token: token,
          dropTargetId: dropTargetId,
          enteredTileIds: enteredTileIds,
          insideContainer: true
        )
      }
      return Transition(
        didActivateDrag: false,
        visualStateChanged: false,
        cleanup: wasInside ? .unchanged : .cancel
      )
    }
  }

  /// Records a drop updating over the strip container. Returns `true` when `.move` should be proposed.
  public mutating func dropUpdatedContainer() -> (accepted: Bool, transition: Transition) {
    switch phase {
    case .idle:
      return (false, Transition())
    case .prepared, .active:
      return (true, dropEnteredContainer())
    }
  }

  /// Records a drop exiting the strip container, scheduling bounded outside-strip cleanup if no
  /// tile drop target remains entered.
  @discardableResult
  public mutating func dropExitedContainer() -> Transition {
    guard case .active(let botId, let token, let dropTargetId, let enteredTileIds, let insideContainer) = phase else {
      return Transition()
    }
    if insideContainer {
      phase = .active(
        botId: botId,
        token: token,
        dropTargetId: dropTargetId,
        enteredTileIds: enteredTileIds,
        insideContainer: false
      )
    }
    let isNowOutside = enteredTileIds.isEmpty
    return Transition(
      didActivateDrag: false,
      visualStateChanged: false,
      cleanup: isNowOutside ? .schedule(token: token, after: Self.outsideStripTimeout) : .unchanged
    )
  }

  /// Completes a drop on a tile or strip container and clears all drag state.
  public mutating func performDrop() -> (handled: Bool, transition: Transition) {
    guard sessionBotId != nil else {
      return (false, Transition())
    }
    return (true, end())
  }

  /// Anti-jitter cooldown check before performing a live reorder swap toward `targetId`.
  public mutating func recordSwap(to targetId: String, now: TimeInterval) -> Bool {
    guard case .active(let botId, _, _, _, _) = phase, botId != targetId else {
      return false
    }
    if lastSwapTargetId == targetId, now - lastSwapTime < Self.swapCooldown {
      return false
    }
    lastSwapTargetId = targetId
    lastSwapTime = now
    return true
  }

  /// Records that the Bot context menu preview appeared.
  ///
  /// Any active drag visual is immediately cleared by demoting to `.prepared(contextMenuPresented: true)`,
  /// while preserving peek-to-drag handoff if the user begins dragging out of the preview.
  @discardableResult
  public mutating func contextMenuDidAppear() -> Transition {
    switch phase {
    case .idle:
      return Transition()
    case .prepared(let botId, let token, let alreadyPresented):
      if !alreadyPresented {
        phase = .prepared(botId: botId, token: token, contextMenuPresented: true)
      }
      return Transition(didActivateDrag: false, visualStateChanged: false, cleanup: .cancel)
    case .active(let botId, let token, _, _, _):
      phase = .prepared(botId: botId, token: token, contextMenuPresented: true)
      lastSwapTargetId = nil
      lastSwapTime = 0
      return Transition(didActivateDrag: false, visualStateChanged: true, cleanup: .cancel)
    }
  }

  /// Records that the Bot context menu preview disappeared.
  ///
  /// If still `.prepared` (no drag started), schedules a short grace timer so the abandoned
  /// long-press clears deterministically without breaking peek-to-drag handoff.
  @discardableResult
  public mutating func contextMenuDidDisappear() -> Transition {
    guard case .prepared(let botId, let token, _) = phase else {
      return Transition()
    }
    phase = .prepared(botId: botId, token: token, contextMenuPresented: false)
    return Transition(
      didActivateDrag: false,
      visualStateChanged: false,
      cleanup: .schedule(token: token, after: Self.contextMenuDismissGrace)
    )
  }

  /// Records that horizontal scrolling began on the strip. Clears unengaged `.prepared` drags and
  /// outside-strip drags without disrupting an in-strip edge auto-scroll.
  @discardableResult
  public mutating func scrollDidBegin() -> Transition {
    switch phase {
    case .idle:
      return Transition()
    case .prepared:
      return end()
    case .active(_, _, _, let enteredTileIds, let insideContainer):
      return (!insideContainer && enteredTileIds.isEmpty) ? end() : Transition()
    }
  }

  /// Responds to SwiftUI `scenePhase` changes: leaving `.active` clears any in-flight drag.
  @discardableResult
  public mutating func scenePhaseChanged(isActive: Bool) -> Transition {
    isActive ? Transition() : end()
  }

  /// Reconciles active drag state against the currently visible Bot IDs without disturbing
  /// in-progress live reorder swaps when only the order of the same set of Bots changed.
  @discardableResult
  public mutating func reconcileVisibleBots(_ visibleBotIds: [String]) -> Transition {
    guard sessionBotId != nil else { return Transition() }
    if visibleBotIds.count <= 1 {
      return end()
    }
    let visible = Set(visibleBotIds)
    switch phase {
    case .idle:
      return Transition()
    case .prepared(let botId, _, _):
      return visible.contains(botId) ? Transition() : end()
    case .active(let botId, let token, let dropTargetId, let enteredTileIds, let insideContainer):
      guard visible.contains(botId) else {
        return end()
      }
      let remainingEntered = enteredTileIds.intersection(visible)
      let nextTarget = dropTargetId.flatMap { visible.contains($0) ? $0 : nil }
      let visualChanged = nextTarget != dropTargetId
      let becameOutside = !enteredTileIds.isEmpty && remainingEntered.isEmpty && !insideContainer
      if remainingEntered != enteredTileIds || visualChanged {
        phase = .active(
          botId: botId,
          token: token,
          dropTargetId: nextTarget,
          enteredTileIds: remainingEntered,
          insideContainer: insideContainer
        )
      }
      return Transition(
        didActivateDrag: false,
        visualStateChanged: visualChanged,
        cleanup: becameOutside ? .schedule(token: token, after: Self.outsideStripTimeout) : .unchanged
      )
    }
  }

  /// Secondary safety net invoked when the drag `NSItemProvider` deallocates. Ignores stale
  /// providers whose token no longer matches the active drag session.
  @discardableResult
  public mutating func providerDidDeallocate(token: Token) -> Transition {
    guard activeToken == token else { return Transition() }
    return end()
  }

  /// Fires when a scheduled cleanup timer elapses for `token`.
  @discardableResult
  public mutating func expire(token: Token) -> Transition {
    guard activeToken == token else { return Transition() }
    switch phase {
    case .idle:
      return Transition()
    case .prepared(_, _, contextMenuPresented: true):
      return Transition()
    case .prepared(_, _, contextMenuPresented: false):
      return end()
    case .active(_, _, _, let enteredTileIds, let insideContainer):
      guard !insideContainer && enteredTileIds.isEmpty else {
        return Transition()
      }
      return end()
    }
  }

  /// Immediately resets all drag state and cancels any pending cleanup timer.
  @discardableResult
  public mutating func end() -> Transition {
    let hadVisual = visibleDraggingId != nil || dropTargetId != nil
    phase = .idle
    lastSwapTargetId = nil
    lastSwapTime = 0
    return Transition(didActivateDrag: false, visualStateChanged: hadVisual, cleanup: .cancel)
  }

  private mutating func allocateToken() -> Token {
    let token = nextToken
    nextToken &+= 1
    if nextToken == 0 {
      nextToken = 1
    }
    return token
  }
}
