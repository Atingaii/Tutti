import Foundation

/// Pure state machine for App Lock's cover window, background lock delay, and automatic unlock
/// eligibility.
public struct AppLockState: Equatable, Sendable {
  /// Scene lifecycle phase mirrored from SwiftUI's `ScenePhase`.
  public enum ScenePhase: Equatable, Sendable {
    case active
    case inactive
    case background
  }

  /// What covers Kettu's main pages.
  public enum Cover: Equatable, Sendable {
    case clear
    case blurred
    case locked
  }

  /// Result of evaluating biometric or device-passcode authentication.
  public enum ConfirmationOutcome: Equatable, Sendable {
    case confirmed
    case cancelled
    case failed(String)
  }

  /// Error thrown when a background App Intent is blocked by App Lock.
  public enum IntentError: Error, Equatable, Sendable {
    case locked
  }

  /// Side effects the app should apply after a state transition.
  public struct Effect: Equatable, Sendable {
    /// Target cover state to display.
    public var cover: Cover
    /// Whether the cover transition should animate.
    public var animated: Bool
    /// Whether the app should start an automatic biometric unlock attempt.
    public var shouldAutoUnlock: Bool

    public init(cover: Cover, animated: Bool, shouldAutoUnlock: Bool = false) {
      self.cover = cover
      self.animated = animated
      self.shouldAutoUnlock = shouldAutoUnlock
    }
  }

  public private(set) var locked: Bool
  /// When Kettu entered `.background` while waiting out a positive lock delay.
  public private(set) var leftAt: Date?
  /// Biometric unlock was cancelled or failed: wait for an explicit tap until Kettu goes to the
  /// background again.
  public private(set) var declined = false
  public private(set) var phase: ScenePhase = .active
  /// Whether Kettu's main pages show, the only ones the lock covers.
  public private(set) var guardsMain = false
  /// Whether App Lock is currently turned on.
  public private(set) var isEnabled: Bool

  public init(isEnabled: Bool, locked: Bool? = nil) {
    self.isEnabled = isEnabled
    self.locked = locked ?? isEnabled
  }

  /// What covers Kettu's main pages: the locked page while locked; when App Lock is on, a blur
  /// only in `.background` so the App Switcher snapshot stays private while transient `.inactive`
  /// overlays (Control Center, Notification Center, system sheets, Face ID prompts) never flash a
  /// white cover.
  public var cover: Cover {
    guard guardsMain, isEnabled else { return .clear }
    if locked { return .locked }
    return phase == .background ? .blurred : .clear
  }

  /// The cover for a specific connected window scene.
  ///
  /// When App Lock is engaged and locked, every connected scene shows `.locked`. When unlocked
  /// with App Lock enabled, any scene currently in `.background` (such as another Stage Manager
  /// space or a closing Split View window) shows `.blurred` so its App Switcher snapshot stays
  /// private while another scene remains active.
  public func cover(forScenePhase scenePhase: ScenePhase) -> Cover {
    guard guardsMain, isEnabled else { return .clear }
    if locked { return .locked }
    return (phase == .background || scenePhase == .background) ? .blurred : .clear
  }

  /// Whether an unlock attempt may start right now.
  public func canUnlock(automatic: Bool, unlocking: Bool) -> Bool {
    guard guardsMain, isEnabled, locked, !unlocking else { return false }
    if automatic && (declined || phase != .active) { return false }
    return true
  }

  /// Whether disabling App Lock may proceed after biometric/passcode confirmation.
  public static func canDisable(confirmation: ConfirmationOutcome) -> Bool {
    confirmation == .confirmed
  }

  /// Whether a background App Intent (`openAppWhenRun = false`) requires biometric confirmation
  /// before accessing private snapshots or sending commands to paired computers.
  ///
  /// Always returns `true` when App Lock is enabled and no live unlocked foreground session
  /// exists — including cold background launches (`state == nil`), locked sessions, backgrounded
  /// sessions, or scenes mid-resume with a pending lock timer.
  public static func backgroundIntentRequiresConfirmation(
    isEnabled: Bool,
    state: AppLockState?
  ) -> Bool {
    guard isEnabled else { return false }
    guard let state else { return true }
    return !state.guardsMain || state.locked || state.phase == .background || state.leftAt != nil
  }

  /// Runs `action` only when App Lock permits the background intent (disabled, already unlocked in
  /// the foreground, or confirmed via `confirm`). Throws `IntentError.locked` without running
  /// `action` when confirmation is cancelled or fails.
  public static func performBackgroundIntent<T>(
    isEnabled: Bool,
    state: AppLockState?,
    isolation: isolated (any Actor)? = #isolation,
    confirm: () async -> ConfirmationOutcome,
    action: () async throws -> T
  ) async throws -> T {
    if backgroundIntentRequiresConfirmation(isEnabled: isEnabled, state: state) {
      guard case .confirmed = await confirm() else {
        throw IntentError.locked
      }
    }
    return try await action()
  }

  /// Whether transitioning from `previous` to `next` should animate when animation is allowed.
  ///
  /// Only unlocking from `.locked` to `.clear` fades smoothly. Covering on `.background` or
  /// locking applies immediately so content never leaks, and clearing `.blurred` on return to
  /// foreground applies immediately so no white veil lingers.
  public static func shouldAnimateCoverChange(from previous: Cover, to next: Cover, allowAnimation: Bool) -> Bool {
    allowAnimation && previous == .locked && next == .clear
  }

  /// Updates whether Kettu's main pages are shown.
  @discardableResult
  public mutating func setGuardsMain(_ shows: Bool) -> Effect {
    let wasGuarding = guardsMain
    guardsMain = shows
    return Effect(
      cover: cover,
      animated: false,
      shouldAutoUnlock: !wasGuarding && shows && canUnlock(automatic: true, unlocking: false)
    )
  }

  /// Synchronizes the user's App Lock setting. Turning App Lock off clears any lock and cover.
  @discardableResult
  public mutating func setEnabled(_ enabled: Bool) -> Effect {
    let previous = cover
    isEnabled = enabled
    if !enabled {
      locked = false
      leftAt = nil
      declined = false
    }
    let next = cover
    return Effect(
      cover: next,
      animated: Self.shouldAnimateCoverChange(from: previous, to: next, allowAnimation: false)
    )
  }

  /// Applies a scene phase change at `now` with the current `isEnabled` and `delaySeconds`.
  @discardableResult
  public mutating func sceneChanged(
    from old: ScenePhase,
    to new: ScenePhase,
    isEnabled: Bool,
    delaySeconds: Int,
    now: Date = .now
  ) -> Effect {
    let previousCover = cover
    self.isEnabled = isEnabled
    if !isEnabled {
      locked = false
      leftAt = nil
      declined = false
    }
    phase = new
    let moved = old != new
    if moved {
      switch new {
      case .background:
        leave(delaySeconds: delaySeconds, now: now)
      case .inactive:
        // Lock before returning from `.background` becomes visible if the grace period elapsed,
        // preventing a brief clear frame during the `.background -> .inactive -> .active` resume.
        if old == .background {
          lockIfTimedOut(delaySeconds: delaySeconds, now: now)
        }
      case .active:
        back(delaySeconds: delaySeconds, now: now)
      }
    }
    let nextCover = cover
    let shouldAutoUnlock = moved && new == .active && canUnlock(automatic: true, unlocking: false)
    return Effect(
      cover: nextCover,
      animated: Self.shouldAnimateCoverChange(
        from: previousCover, to: nextCover, allowAnimation: new != .background),
      shouldAutoUnlock: shouldAutoUnlock
    )
  }

  /// Records a successful unlock.
  @discardableResult
  public mutating func didUnlock() -> Effect {
    let previousCover = cover
    locked = false
    leftAt = nil
    declined = false
    let nextCover = cover
    return Effect(
      cover: nextCover,
      animated: Self.shouldAnimateCoverChange(
        from: previousCover, to: nextCover, allowAnimation: phase != .background)
    )
  }

  /// Records a cancelled or failed unlock attempt.
  public mutating func didDeclineUnlock() {
    declined = true
  }

  private mutating func leave(delaySeconds: Int, now: Date) {
    declined = false
    guard isEnabled, !locked else { return }
    if delaySeconds <= 0 {
      locked = true
      leftAt = nil
    } else if leftAt == nil {
      leftAt = now
    }
  }

  private mutating func lockIfTimedOut(delaySeconds: Int, now: Date) {
    guard isEnabled, let leftAt else { return }
    if now.timeIntervalSince(leftAt) >= Double(delaySeconds) {
      locked = true
      self.leftAt = nil
    }
  }

  private mutating func back(delaySeconds: Int, now: Date) {
    defer { leftAt = nil }
    lockIfTimedOut(delaySeconds: delaySeconds, now: now)
  }
}

/// Multi-window coordinator that aggregates lifecycle phases across all connected `UIWindowScene`s
/// (iPad Split View, Stage Manager, Slide Over) and computes the cover state for every connected
/// scene.
public struct MultiSceneAppLockState<SceneID: Hashable & Sendable>: Equatable, Sendable {
  /// Side effects to apply across all connected window scenes after a state or scene change.
  public struct Update: Equatable, Sendable {
    /// Target cover state for each currently connected scene.
    public var coversByScene: [SceneID: AppLockState.Cover]
    /// Scene IDs that just disconnected and must have their cover windows detached and removed.
    public var removedScenes: Set<SceneID>
    /// Whether cover transitions from `.locked` to `.clear` should animate.
    public var animated: Bool
    /// Whether the app should start an automatic biometric unlock prompt.
    public var shouldAutoUnlock: Bool

    public init(
      coversByScene: [SceneID: AppLockState.Cover],
      removedScenes: Set<SceneID> = [],
      animated: Bool,
      shouldAutoUnlock: Bool = false
    ) {
      self.coversByScene = coversByScene
      self.removedScenes = removedScenes
      self.animated = animated
      self.shouldAutoUnlock = shouldAutoUnlock
    }
  }

  public private(set) var lock: AppLockState
  public private(set) var scenePhases: [SceneID: AppLockState.ScenePhase] = [:]

  public init(isEnabled: Bool, locked: Bool? = nil) {
    self.lock = AppLockState(isEnabled: isEnabled, locked: locked)
  }

  /// Effective app-level phase across all connected scenes: `.active` if any scene is active,
  /// `.inactive` if any is inactive, otherwise `.background`.
  public var aggregatePhase: AppLockState.ScenePhase {
    Self.aggregate(scenePhases.values)
  }

  /// Target cover for every currently connected scene.
  public var coversByScene: [SceneID: AppLockState.Cover] {
    scenePhases.mapValues { lock.cover(forScenePhase: $0) }
  }

  public static func aggregate<S: Sequence>(
    _ phases: S
  ) -> AppLockState.ScenePhase where S.Element == AppLockState.ScenePhase {
    var hasInactive = false
    for phase in phases {
      switch phase {
      case .active: return .active
      case .inactive: hasInactive = true
      case .background: continue
      }
    }
    return hasInactive ? .inactive : .background
  }

  /// Registers a newly connected window scene and immediately returns covers for all scenes.
  @discardableResult
  public mutating func connect(
    scene: SceneID,
    phase: AppLockState.ScenePhase,
    isEnabled: Bool,
    delaySeconds: Int,
    now: Date = .now
  ) -> Update {
    scenePhaseChanged(
      scene: scene,
      to: phase,
      isEnabled: isEnabled,
      delaySeconds: delaySeconds,
      now: now
    )
  }

  /// Records a lifecycle phase change for a single connected scene and updates the aggregate lock
  /// state.
  @discardableResult
  public mutating func scenePhaseChanged(
    scene: SceneID,
    to phase: AppLockState.ScenePhase,
    isEnabled: Bool,
    delaySeconds: Int,
    now: Date = .now
  ) -> Update {
    let oldAggregate = lock.phase
    scenePhases[scene] = phase
    let newAggregate = aggregatePhase
    let effect = lock.sceneChanged(
      from: oldAggregate,
      to: newAggregate,
      isEnabled: isEnabled,
      delaySeconds: delaySeconds,
      now: now
    )
    return Update(
      coversByScene: coversByScene,
      animated: effect.animated,
      shouldAutoUnlock: effect.shouldAutoUnlock
    )
  }

  /// Removes a disconnected scene so only its cover window is detached while every remaining scene
  /// stays covered and continues tracking lifecycle updates cleanly.
  @discardableResult
  public mutating func disconnect(
    scene: SceneID,
    isEnabled: Bool,
    delaySeconds: Int,
    now: Date = .now
  ) -> Update {
    let oldAggregate = lock.phase
    scenePhases.removeValue(forKey: scene)
    let newAggregate = aggregatePhase
    let effect = lock.sceneChanged(
      from: oldAggregate,
      to: newAggregate,
      isEnabled: isEnabled,
      delaySeconds: delaySeconds,
      now: now
    )
    return Update(
      coversByScene: coversByScene,
      removedScenes: [scene],
      animated: effect.animated,
      shouldAutoUnlock: effect.shouldAutoUnlock
    )
  }

  /// Reconciles tracked scenes against the currently connected scenes: prunes vanished scenes and
  /// registers unseen ones while preserving authoritative phases for scenes already tracked.
  @discardableResult
  public mutating func reconcile(
    connectedScenes: [SceneID: AppLockState.ScenePhase],
    isEnabled: Bool,
    delaySeconds: Int,
    now: Date = .now
  ) -> Update {
    var removed: Set<SceneID> = []
    for id in scenePhases.keys where connectedScenes[id] == nil {
      scenePhases.removeValue(forKey: id)
      removed.insert(id)
    }
    var added = false
    for (id, phase) in connectedScenes where scenePhases[id] == nil {
      scenePhases[id] = phase
      added = true
    }
    guard !scenePhases.isEmpty || !removed.isEmpty else {
      let effect = lock.setEnabled(isEnabled)
      return Update(
        coversByScene: [:],
        removedScenes: removed,
        animated: effect.animated,
        shouldAutoUnlock: effect.shouldAutoUnlock
      )
    }
    let oldAggregate = lock.phase
    let newAggregate = aggregatePhase
    let effect =
      if added || !removed.isEmpty || oldAggregate != newAggregate || lock.isEnabled != isEnabled {
        lock.sceneChanged(
          from: oldAggregate,
          to: newAggregate,
          isEnabled: isEnabled,
          delaySeconds: delaySeconds,
          now: now
        )
      } else {
        AppLockState.Effect(cover: lock.cover, animated: false)
      }
    return Update(
      coversByScene: coversByScene,
      removedScenes: removed,
      animated: effect.animated,
      shouldAutoUnlock: effect.shouldAutoUnlock
    )
  }

  /// Fallback for environments with no connected `UIWindowScene`s.
  @discardableResult
  public mutating func fallbackSceneChanged(
    from old: AppLockState.ScenePhase,
    to new: AppLockState.ScenePhase,
    isEnabled: Bool,
    delaySeconds: Int,
    now: Date = .now
  ) -> Update {
    let effect = lock.sceneChanged(
      from: old,
      to: new,
      isEnabled: isEnabled,
      delaySeconds: delaySeconds,
      now: now
    )
    return Update(
      coversByScene: coversByScene,
      animated: effect.animated,
      shouldAutoUnlock: effect.shouldAutoUnlock
    )
  }

  @discardableResult
  public mutating func setGuardsMain(_ shows: Bool) -> Update {
    let effect = lock.setGuardsMain(shows)
    return Update(
      coversByScene: coversByScene,
      animated: effect.animated,
      shouldAutoUnlock: effect.shouldAutoUnlock
    )
  }

  @discardableResult
  public mutating func setEnabled(_ enabled: Bool) -> Update {
    let effect = lock.setEnabled(enabled)
    return Update(
      coversByScene: coversByScene,
      animated: effect.animated,
      shouldAutoUnlock: effect.shouldAutoUnlock
    )
  }

  @discardableResult
  public mutating func didUnlock() -> Update {
    let effect = lock.didUnlock()
    return Update(
      coversByScene: coversByScene,
      animated: effect.animated,
      shouldAutoUnlock: effect.shouldAutoUnlock
    )
  }

  public mutating func didDeclineUnlock() {
    lock.didDeclineUnlock()
  }
}
