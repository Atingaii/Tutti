import Foundation

/// Pure state machine for the terminal biometric lock: five-minute away timeout, transient
/// `.inactive` immunity, in-flight authentication guard, decline suppression, and App Lock
/// coordination.
public struct TerminalLockState: Equatable, Sendable {
  /// Default duration the user may be away from the terminal before biometric authentication is
  /// required again.
  public static let awayLimit: TimeInterval = 5 * 60

  public typealias ScenePhase = AppLockState.ScenePhase

  /// Result of a biometric or passcode evaluation.
  public enum UnlockOutcome: Equatable, Sendable {
    case confirmed
    case cancelled
    case failed(String)
  }

  /// How the persisted "left terminal at" timestamp should be updated after a transition.
  public enum Persistence: Equatable, Sendable {
    case unchanged
    case save(Date)
    case clear
  }

  /// Side effects the host view should apply after a state transition.
  public struct Effect: Equatable, Sendable {
    /// Whether the view should start an automatic biometric unlock attempt now.
    public var shouldAutoUnlock: Bool
    /// How the persisted away timestamp should be updated.
    public var persistence: Persistence

    public init(shouldAutoUnlock: Bool = false, persistence: Persistence = .unchanged) {
      self.shouldAutoUnlock = shouldAutoUnlock
      self.persistence = persistence
    }
  }

  /// Whether the terminal is currently locked behind biometric authentication.
  public private(set) var locked = false
  /// Whether a biometric authentication prompt is currently in flight.
  public private(set) var unlocking = false
  /// Whether the user cancelled or failed the last unlock attempt while staying in the foreground.
  public private(set) var declined = false
  /// Error description from the last failed unlock attempt.
  public private(set) var failure: String?
  /// Whether a terminal surface is currently active on screen.
  public private(set) var isPresent = false
  /// Recorded time when the user last left an unlocked terminal.
  public private(set) var leftAt: Date?
  /// Current scene lifecycle phase.
  public private(set) var phase: ScenePhase = .active
  /// Whether App Lock is currently covering or authenticating over the app.
  public private(set) var appLocked = false

  /// Duration away before the terminal locks.
  public let awayLimit: TimeInterval

  /// Whether an automatic biometric prompt is still owed for the current locked foreground stay.
  private var needsAutoUnlock = false
  /// Monotonically increasing generation bumped on background/leave so stale in-flight outcomes
  /// cannot pollute a subsequent foreground cycle.
  private var unlockGeneration: UInt64 = 0
  /// Generation of the currently running authentication attempt, if any.
  private var activeAttemptGeneration: UInt64?

  public init(awayLimit: TimeInterval = Self.awayLimit) {
    self.awayLimit = awayLimit
  }

  /// Whether an automatic biometric unlock may start right now.
  public var canAutoUnlock: Bool {
    isPresent && locked && needsAutoUnlock && !declined && !unlocking && phase == .active && !appLocked
  }

  /// Called when a terminal surface appears on screen.
  ///
  /// Locks if `storedLeftAt` is at least `awayLimit` in the past; otherwise clears any stale leave
  /// timestamp so later transient `.inactive -> .active` transitions cannot lock an active view.
  @discardableResult
  public mutating func arrive(
    storedLeftAt: Date?,
    phase: ScenePhase = .active,
    appLocked: Bool = false,
    now: Date = .now
  ) -> Effect {
    self.phase = phase
    self.appLocked = appLocked

    if isPresent {
      return Effect(shouldAutoUnlock: canAutoUnlock, persistence: .unchanged)
    }

    isPresent = true
    let candidateLeftAt = leftAt ?? storedLeftAt

    if locked {
      leftAt = candidateLeftAt
      if !declined && !unlocking {
        needsAutoUnlock = true
      }
      return Effect(shouldAutoUnlock: canAutoUnlock, persistence: .unchanged)
    }

    if let left = candidateLeftAt, now.timeIntervalSince(left) >= awayLimit {
      locked = true
      leftAt = left
      declined = false
      failure = nil
      needsAutoUnlock = true
      return Effect(shouldAutoUnlock: canAutoUnlock, persistence: .unchanged)
    }

    locked = false
    leftAt = nil
    declined = false
    failure = nil
    needsAutoUnlock = false
    return Effect(
      shouldAutoUnlock: false,
      persistence: storedLeftAt != nil ? .clear : .unchanged
    )
  }

  /// Called when a terminal view disappears from screen.
  ///
  /// Only records `now` when the user actually had an unlocked terminal open, so dismissing a
  /// locked terminal (or a shared surface page showing only a device) can never reset the timer
  /// and bypass authentication.
  @discardableResult
  public mutating func leave(now: Date = .now) -> Effect {
    guard isPresent else {
      return Effect(shouldAutoUnlock: false, persistence: .unchanged)
    }

    isPresent = false
    needsAutoUnlock = false
    declined = false
    unlockGeneration &+= 1

    guard !locked else {
      return Effect(shouldAutoUnlock: false, persistence: .unchanged)
    }

    if leftAt == nil {
      leftAt = now
      return Effect(shouldAutoUnlock: false, persistence: .save(now))
    }

    return Effect(shouldAutoUnlock: false, persistence: .unchanged)
  }

  /// Applies a scene phase transition while the terminal view is mounted.
  @discardableResult
  public mutating func sceneChanged(
    from old: ScenePhase,
    to new: ScenePhase,
    appLocked: Bool = false,
    now: Date = .now
  ) -> Effect {
    self.phase = new
    self.appLocked = appLocked

    guard isPresent, old != new else {
      return Effect(shouldAutoUnlock: false, persistence: .unchanged)
    }

    switch new {
    case .background:
      declined = false
      unlockGeneration &+= 1
      if locked {
        needsAutoUnlock = true
        return Effect(shouldAutoUnlock: false, persistence: .unchanged)
      }
      if leftAt == nil {
        leftAt = now
        return Effect(shouldAutoUnlock: false, persistence: .save(now))
      }
      return Effect(shouldAutoUnlock: false, persistence: .unchanged)

    case .inactive:
      // Transient `.active -> .inactive` transitions (Face ID sheets, Control Center, system
      // alerts) never lock or write a leave timestamp. Only returning from `.background` checks
      // the timeout early so no unlocked frame flashes before `.active`.
      if old == .background {
        lockIfTimedOut(now: now)
      }
      return Effect(shouldAutoUnlock: false, persistence: .unchanged)

    case .active:
      if !locked {
        if let left = leftAt {
          if now.timeIntervalSince(left) >= awayLimit {
            locked = true
            declined = false
            failure = nil
            needsAutoUnlock = true
            return Effect(shouldAutoUnlock: canAutoUnlock, persistence: .unchanged)
          }
          leftAt = nil
          needsAutoUnlock = false
          return Effect(shouldAutoUnlock: false, persistence: .clear)
        }
        return Effect(shouldAutoUnlock: false, persistence: .unchanged)
      }
      return Effect(shouldAutoUnlock: canAutoUnlock, persistence: .unchanged)
    }
  }

  /// Updates whether App Lock is currently locking or authenticating over the app.
  @discardableResult
  public mutating func appLockChanged(_ appLocked: Bool) -> Effect {
    self.appLocked = appLocked
    return Effect(shouldAutoUnlock: canAutoUnlock, persistence: .unchanged)
  }

  /// Attempts to start a biometric unlock and returns an attempt token when allowed.
  ///
  /// Acts as an in-flight guard against concurrent prompts and prevents automatic re-prompting
  /// after cancellation or failure until the next leave/background cycle.
  public mutating func beginUnlock(automatic: Bool) -> UInt64? {
    guard isPresent, locked, !unlocking, !appLocked else { return nil }
    if automatic {
      guard needsAutoUnlock, !declined, phase == .active else { return nil }
    }
    unlockGeneration &+= 1
    let attempt = unlockGeneration
    activeAttemptGeneration = attempt
    unlocking = true
    needsAutoUnlock = false
    return attempt
  }

  /// Records the completion of the biometric evaluation identified by `attempt`.
  @discardableResult
  public mutating func finishUnlock(attempt: UInt64, outcome: UnlockOutcome) -> Effect {
    guard activeAttemptGeneration == attempt else {
      return Effect(shouldAutoUnlock: false, persistence: .unchanged)
    }

    unlocking = false
    activeAttemptGeneration = nil

    // If the app went to `.background` or the view left while authentication was in flight, drop
    // the stale result so a system cancellation cannot suppress the next foreground prompt, and
    // trigger a fresh automatic prompt if the user is already back in `.active`.
    guard attempt == unlockGeneration, isPresent, phase != .background else {
      return Effect(shouldAutoUnlock: canAutoUnlock, persistence: .unchanged)
    }

    switch outcome {
    case .confirmed:
      locked = false
      declined = false
      failure = nil
      leftAt = nil
      needsAutoUnlock = false
      return Effect(shouldAutoUnlock: false, persistence: .clear)
    case .cancelled:
      declined = true
      failure = nil
      needsAutoUnlock = false
      return Effect(shouldAutoUnlock: false, persistence: .unchanged)
    case .failed(let message):
      declined = true
      failure = message
      needsAutoUnlock = false
      return Effect(shouldAutoUnlock: false, persistence: .unchanged)
    }
  }

  private mutating func lockIfTimedOut(now: Date) {
    guard !locked, let left = leftAt else { return }
    if now.timeIntervalSince(left) >= awayLimit {
      locked = true
      declined = false
      failure = nil
      needsAutoUnlock = true
    }
  }
}
