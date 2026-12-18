import Foundation
import KettuKit
import Observation
import SwiftUI

/// Face ID or the passcode before the terminal shows again after the user has been away from it
/// for five minutes. When the user left is kept across launches, so a relaunch counts too.
@Observable
final class TerminalLock {
  static let awayLimit: TimeInterval = TerminalLockState.awayLimit
  private static let key = "terminalLeftAt"

  private var state = TerminalLockState()

  var locked: Bool { state.locked }
  var unlocking: Bool { state.unlocking }
  var failure: String? { state.failure }

  /// The terminal comes on screen: locks when the user left it at least `awayLimit` ago, otherwise
  /// clears any stale leave timestamp so transient `.inactive` transitions cannot lock it.
  @discardableResult
  func arrive(phase: ScenePhase = .active, appLocked: Bool = false, now: Date = .now) -> Bool {
    let effect = state.arrive(
      storedLeftAt: Self.storedLeftAt(),
      phase: AppLockState.ScenePhase(phase),
      appLocked: appLocked,
      now: now)
    applyPersistence(effect.persistence)
    return effect.shouldAutoUnlock
  }

  /// The terminal leaves the screen: records when the user left only if the terminal was unlocked.
  func leave(now: Date = .now) {
    let effect = state.leave(now: now)
    applyPersistence(effect.persistence)
  }

  /// Applies a scene phase transition while the terminal view is mounted and returns whether an
  /// automatic unlock prompt should start.
  @discardableResult
  func sceneChanged(
    from old: ScenePhase, to new: ScenePhase, appLocked: Bool = false, now: Date = .now
  ) -> Bool {
    let effect = state.sceneChanged(
      from: AppLockState.ScenePhase(old),
      to: AppLockState.ScenePhase(new),
      appLocked: appLocked,
      now: now)
    applyPersistence(effect.persistence)
    return effect.shouldAutoUnlock
  }

  /// Syncs App Lock visibility so a deferred terminal unlock runs once App Lock finishes and the
  /// scene returns to `.active`.
  @discardableResult
  func appLockChanged(_ appLocked: Bool) -> Bool {
    let effect = state.appLockChanged(appLocked)
    applyPersistence(effect.persistence)
    return effect.shouldAutoUnlock
  }

  func unlock(automatic: Bool = false) async {
    guard let attempt = state.beginUnlock(automatic: automatic) else { return }
    let outcome: TerminalLockState.UnlockOutcome =
      switch await AppLock.confirm(reason: String(localized: "Unlock the terminal")) {
      case .confirmed: .confirmed
      case .cancelled: .cancelled
      case .failed(let message): .failed(message)
      }
    let effect = state.finishUnlock(attempt: attempt, outcome: outcome)
    applyPersistence(effect.persistence)
    if effect.shouldAutoUnlock {
      await unlock(automatic: true)
    }
  }

  private func applyPersistence(_ persistence: TerminalLockState.Persistence) {
    switch persistence {
    case .unchanged:
      break
    case .save(let date):
      UserDefaults.standard.set(date.timeIntervalSince1970, forKey: Self.key)
    case .clear:
      UserDefaults.standard.removeObject(forKey: Self.key)
    }
  }

  private static func storedLeftAt() -> Date? {
    let timestamp = UserDefaults.standard.double(forKey: key)
    return timestamp > 0 ? Date(timeIntervalSince1970: timestamp) : nil
  }
}
