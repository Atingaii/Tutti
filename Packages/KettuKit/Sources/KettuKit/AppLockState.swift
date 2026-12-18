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

  /// Whether an unlock attempt may start right now.
  public func canUnlock(automatic: Bool, unlocking: Bool) -> Bool {
    guard isEnabled, locked, !unlocking else { return false }
    if automatic && (declined || phase != .active) { return false }
    return true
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
    guardsMain = shows
    return Effect(cover: cover, animated: false)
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
