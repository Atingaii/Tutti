import Foundation
import KettuKit
import Testing

@Suite("TerminalLockState")
struct TerminalLockStateTests {
  @Test func openingAfterAwayLimitUnlocksOnceWithoutLoopingOnInactiveToActive() {
    let leftAt = Date(timeIntervalSinceReferenceDate: 1_000)
    let openAt = leftAt.addingTimeInterval(TerminalLockState.awayLimit + 30)
    var state = TerminalLockState()

    // Arriving after more than 5 minutes locks and schedules one automatic biometric prompt.
    let arrived = state.arrive(storedLeftAt: leftAt, phase: .active, now: openAt)
    #expect(state.locked)
    #expect(arrived.shouldAutoUnlock)
    #expect(arrived.persistence == .unchanged)

    let attempt = state.beginUnlock(automatic: true)
    #expect(attempt != nil)
    #expect(state.unlocking)

    // Presenting the system Face ID sheet transitions active -> inactive.
    let sheetShown = state.sceneChanged(
      from: .active, to: .inactive, now: openAt.addingTimeInterval(0.1))
    #expect(!sheetShown.shouldAutoUnlock)
    #expect(sheetShown.persistence == .unchanged)
    #expect(state.locked)

    // Face ID succeeds while the system sheet is dismissing: unlocks and clears persisted leftAt.
    let finished = state.finishUnlock(attempt: attempt!, outcome: .confirmed)
    #expect(!state.locked)
    #expect(!state.unlocking)
    #expect(state.leftAt == nil)
    #expect(!finished.shouldAutoUnlock)
    #expect(finished.persistence == .clear)

    // Dismissing the Face ID sheet transitions inactive -> active: must NOT re-lock or re-prompt.
    let sheetDismissed = state.sceneChanged(
      from: .inactive, to: .active, now: openAt.addingTimeInterval(0.6))
    #expect(!state.locked)
    #expect(!sheetDismissed.shouldAutoUnlock)
    #expect(sheetDismissed.persistence == .unchanged)

    // Subsequent transient overlays (Control Center, Notification Center) must stay unlocked.
    let toInactive = state.sceneChanged(
      from: .active, to: .inactive, now: openAt.addingTimeInterval(10))
    let backActive = state.sceneChanged(
      from: .inactive, to: .active, now: openAt.addingTimeInterval(12))
    #expect(!state.locked)
    #expect(!toInactive.shouldAutoUnlock)
    #expect(!backActive.shouldAutoUnlock)
  }

  @Test func cancelledOrFailedFaceIDDoesNotLoopOnSheetDismissalButAllowsManualRetry() {
    let leftAt = Date(timeIntervalSinceReferenceDate: 2_000)
    let openAt = leftAt.addingTimeInterval(TerminalLockState.awayLimit + 5)
    var state = TerminalLockState()

    let arrived = state.arrive(storedLeftAt: leftAt, phase: .active, now: openAt)
    #expect(arrived.shouldAutoUnlock)

    let first = state.beginUnlock(automatic: true)!
    _ = state.sceneChanged(from: .active, to: .inactive, now: openAt.addingTimeInterval(0.1))

    // User taps Cancel on the Face ID sheet.
    let cancelled = state.finishUnlock(attempt: first, outcome: .cancelled)
    #expect(state.locked)
    #expect(state.declined)
    #expect(state.failure == nil)
    #expect(!cancelled.shouldAutoUnlock)
    #expect(cancelled.persistence == .unchanged)

    // Returning to active as the cancelled Face ID sheet closes must NOT auto-prompt again.
    let backActive = state.sceneChanged(
      from: .inactive, to: .active, now: openAt.addingTimeInterval(0.4))
    #expect(state.locked)
    #expect(!backActive.shouldAutoUnlock)
    #expect(state.beginUnlock(automatic: true) == nil)

    // Tapping the explicit Unlock button starts a manual retry even while declined.
    let manual = state.beginUnlock(automatic: false)
    #expect(manual != nil)
    _ = state.sceneChanged(from: .active, to: .inactive, now: openAt.addingTimeInterval(1))
    let failed = state.finishUnlock(attempt: manual!, outcome: .failed("Biometry failed"))
    #expect(state.locked)
    #expect(state.declined)
    #expect(state.failure == "Biometry failed")
    #expect(!failed.shouldAutoUnlock)

    let afterFailedSheet = state.sceneChanged(
      from: .inactive, to: .active, now: openAt.addingTimeInterval(1.5))
    #expect(!afterFailedSheet.shouldAutoUnlock)

    // Second manual tap succeeds and clears both failure and persisted leave timestamp.
    let retry = state.beginUnlock(automatic: false)!
    let unlocked = state.finishUnlock(attempt: retry, outcome: .confirmed)
    #expect(!state.locked)
    #expect(!state.declined)
    #expect(state.failure == nil)
    #expect(unlocked.persistence == .clear)
  }

  @Test func activeTransitionArrivingBeforeAuthCallbackDoesNotStartDuplicatePrompt() {
    let leftAt = Date(timeIntervalSinceReferenceDate: 3_000)
    let openAt = leftAt.addingTimeInterval(TerminalLockState.awayLimit + 1)
    var state = TerminalLockState()

    _ = state.arrive(storedLeftAt: leftAt, phase: .active, now: openAt)
    let attempt = state.beginUnlock(automatic: true)!
    _ = state.sceneChanged(from: .active, to: .inactive, now: openAt.addingTimeInterval(0.1))

    // Scene becomes active before LAContext's async completion resumes.
    let earlyActive = state.sceneChanged(
      from: .inactive, to: .active, now: openAt.addingTimeInterval(0.3))
    #expect(!earlyActive.shouldAutoUnlock)
    #expect(state.beginUnlock(automatic: true) == nil)
    #expect(state.beginUnlock(automatic: false) == nil)

    let finished = state.finishUnlock(attempt: attempt, outcome: .confirmed)
    #expect(!state.locked)
    #expect(finished.persistence == .clear)
    #expect(!finished.shouldAutoUnlock)
  }

  @Test func concurrentUnlockCallsAreGuardedAndEvaluateOnlyOnce() async {
    let leftAt = Date(timeIntervalSinceReferenceDate: 4_000)
    let openAt = leftAt.addingTimeInterval(TerminalLockState.awayLimit + 10)

    actor AuthRunner {
      var state = TerminalLockState()
      var evaluateCalls = 0

      init(leftAt: Date, openAt: Date) {
        _ = state.arrive(storedLeftAt: leftAt, phase: .active, now: openAt)
      }

      func unlock(automatic: Bool) async {
        guard let attempt = state.beginUnlock(automatic: automatic) else { return }
        evaluateCalls += 1
        try? await Task.sleep(for: .milliseconds(25))
        _ = state.finishUnlock(attempt: attempt, outcome: .confirmed)
      }

      func snapshot() -> (locked: Bool, unlocking: Bool, calls: Int) {
        (state.locked, state.unlocking, evaluateCalls)
      }
    }

    let runner = AuthRunner(leftAt: leftAt, openAt: openAt)
    await withTaskGroup(of: Void.self) { group in
      group.addTask { await runner.unlock(automatic: true) }
      group.addTask { await runner.unlock(automatic: true) }
      group.addTask { await runner.unlock(automatic: false) }
    }

    let result = await runner.snapshot()
    #expect(!result.locked)
    #expect(!result.unlocking)
    #expect(result.calls == 1)
  }

  @Test func reopeningWithinGracePeriodClearsLeaveTimeAndDoesNotPrompt() {
    let leaveAt = Date(timeIntervalSinceReferenceDate: 5_000)
    var first = TerminalLockState()

    // First open with no prior timestamp stays unlocked.
    let initial = first.arrive(storedLeftAt: nil, phase: .active, now: leaveAt.addingTimeInterval(-60))
    #expect(!first.locked)
    #expect(!initial.shouldAutoUnlock)
    #expect(initial.persistence == .unchanged)

    // Leaving saves the timestamp.
    let left = first.leave(now: leaveAt)
    #expect(left.persistence == .save(leaveAt))

    // Reopening 4 minutes later (within the 5-minute grace period) stays unlocked and clears
    // storedLeftAt so staying active past leaveAt + 5m does not lock on transient .inactive.
    var second = TerminalLockState()
    let reopenAt = leaveAt.addingTimeInterval(240)
    let reopened = second.arrive(storedLeftAt: leaveAt, phase: .active, now: reopenAt)
    #expect(!second.locked)
    #expect(!reopened.shouldAutoUnlock)
    #expect(reopened.persistence == .clear)

    // Two minutes later (6 minutes after leaveAt), a transient Control Center pull must NOT lock.
    let pastOriginalLimit = leaveAt.addingTimeInterval(360)
    _ = second.sceneChanged(from: .active, to: .inactive, now: pastOriginalLimit)
    let backActive = second.sceneChanged(
      from: .inactive, to: .active, now: pastOriginalLimit.addingTimeInterval(2))
    #expect(!second.locked)
    #expect(!backActive.shouldAutoUnlock)
  }

  @Test func repeatedArriveWhileAlreadyUnlockedInSameOpenDoesNotRePrompt() {
    let leftAt = Date(timeIntervalSinceReferenceDate: 6_000)
    let openAt = leftAt.addingTimeInterval(TerminalLockState.awayLimit + 60)
    var state = TerminalLockState()

    _ = state.arrive(storedLeftAt: leftAt, phase: .active, now: openAt)
    let attempt = state.beginUnlock(automatic: true)!
    _ = state.finishUnlock(attempt: attempt, outcome: .confirmed)
    #expect(!state.locked)

    // Re-running arrive (e.g., view update or task restart) stays unlocked and does not prompt.
    let again = state.arrive(storedLeftAt: nil, phase: .active, now: openAt.addingTimeInterval(1))
    #expect(!state.locked)
    #expect(!again.shouldAutoUnlock)
    #expect(again.persistence == .unchanged)
  }

  @Test func backgroundingPastAwayLimitLocksBeforeForegroundBecomesVisible() {
    let start = Date(timeIntervalSinceReferenceDate: 7_000)
    var state = TerminalLockState()
    _ = state.arrive(storedLeftAt: nil, phase: .active, now: start)

    // Active -> inactive does not save leave time; entering background does.
    let inactive = state.sceneChanged(from: .active, to: .inactive, now: start.addingTimeInterval(10))
    #expect(inactive.persistence == .unchanged)

    let bgTime = start.addingTimeInterval(10)
    let background = state.sceneChanged(from: .inactive, to: .background, now: bgTime)
    #expect(!state.locked)
    #expect(background.persistence == .save(bgTime))

    // Returning after 5 minutes locks on .background -> .inactive so no unlocked frame leaks.
    let resumeInactive = state.sceneChanged(
      from: .background, to: .inactive, now: bgTime.addingTimeInterval(TerminalLockState.awayLimit))
    #expect(state.locked)
    #expect(!resumeInactive.shouldAutoUnlock)

    // Reaching .active triggers exactly one automatic prompt.
    let resumeActive = state.sceneChanged(
      from: .inactive, to: .active, now: bgTime.addingTimeInterval(TerminalLockState.awayLimit + 0.2))
    #expect(state.locked)
    #expect(resumeActive.shouldAutoUnlock)

    // Unlocking clears the leave timestamp and settles cleanly on inactive -> active.
    let attempt = state.beginUnlock(automatic: true)!
    _ = state.sceneChanged(
      from: .active, to: .inactive, now: bgTime.addingTimeInterval(TerminalLockState.awayLimit + 0.3))
    let unlocked = state.finishUnlock(attempt: attempt, outcome: .confirmed)
    #expect(!state.locked)
    #expect(unlocked.persistence == .clear)

    let settled = state.sceneChanged(
      from: .inactive, to: .active, now: bgTime.addingTimeInterval(TerminalLockState.awayLimit + 0.8))
    #expect(!state.locked)
    #expect(!settled.shouldAutoUnlock)
  }

  @Test func backgroundingWithinAwayLimitReturnsUnlockedAndPreservesOriginalTimestampOnAbortedResume() {
    let start = Date(timeIntervalSinceReferenceDate: 8_000)
    var state = TerminalLockState()
    _ = state.arrive(storedLeftAt: nil, phase: .active, now: start)

    // Short background excursion stays unlocked and clears leave time on return.
    _ = state.sceneChanged(from: .active, to: .background, now: start)
    _ = state.sceneChanged(from: .background, to: .inactive, now: start.addingTimeInterval(120))
    let backEarly = state.sceneChanged(
      from: .inactive, to: .active, now: start.addingTimeInterval(121))
    #expect(!state.locked)
    #expect(!backEarly.shouldAutoUnlock)
    #expect(backEarly.persistence == .clear)

    // Second background excursion with an aborted resume must keep the earliest background time.
    let bg2 = start.addingTimeInterval(200)
    _ = state.sceneChanged(from: .active, to: .background, now: bg2)
    _ = state.sceneChanged(from: .background, to: .inactive, now: bg2.addingTimeInterval(200))
    let backToBg = state.sceneChanged(
      from: .inactive, to: .background, now: bg2.addingTimeInterval(210))
    #expect(backToBg.persistence == .unchanged)
    #expect(state.leftAt == bg2)

    // Passing the original 5-minute mark locks even though the second background was only 95s ago.
    let resumePastLimit = state.sceneChanged(
      from: .background, to: .inactive, now: bg2.addingTimeInterval(305))
    #expect(state.locked)
    #expect(!resumePastLimit.shouldAutoUnlock)
  }

  @Test func returningPastLimitBetweenInactiveAndActiveStillLocks() {
    let bgTime = Date(timeIntervalSinceReferenceDate: 9_000)
    var state = TerminalLockState()
    _ = state.arrive(storedLeftAt: nil, phase: .active, now: bgTime)
    _ = state.sceneChanged(from: .active, to: .background, now: bgTime)

    let resumeInactive = state.sceneChanged(
      from: .background, to: .inactive, now: bgTime.addingTimeInterval(TerminalLockState.awayLimit - 1))
    #expect(!state.locked)
    #expect(resumeInactive.persistence == .unchanged)

    let resumeActive = state.sceneChanged(
      from: .inactive, to: .active, now: bgTime.addingTimeInterval(TerminalLockState.awayLimit + 1))
    #expect(state.locked)
    #expect(resumeActive.shouldAutoUnlock)
  }

  @Test func leavingWhileLockedDoesNotResetPersistedTimestamp() {
    let oldLeftAt = Date(timeIntervalSinceReferenceDate: 10_000)
    let openAt = oldLeftAt.addingTimeInterval(TerminalLockState.awayLimit + 60)
    var state = TerminalLockState()

    _ = state.arrive(storedLeftAt: oldLeftAt, phase: .active, now: openAt)
    #expect(state.locked)

    // Dismissing the terminal without unlocking must NOT overwrite oldLeftAt with openAt.
    let left = state.leave(now: openAt.addingTimeInterval(5))
    #expect(left.persistence == .unchanged)

    // Reopening immediately afterwards must still require authentication.
    var reopened = TerminalLockState()
    let arriveAgain = reopened.arrive(
      storedLeftAt: oldLeftAt, phase: .active, now: openAt.addingTimeInterval(6))
    #expect(reopened.locked)
    #expect(arriveAgain.shouldAutoUnlock)
  }

  @Test func appLockDefersTerminalPromptUntilAppLockFinishesAndSceneIsActive() {
    let bgTime = Date(timeIntervalSinceReferenceDate: 11_000)
    var state = TerminalLockState()
    _ = state.arrive(storedLeftAt: nil, phase: .active, now: bgTime)
    _ = state.sceneChanged(from: .active, to: .background, now: bgTime)

    let resumeTime = bgTime.addingTimeInterval(TerminalLockState.awayLimit + 60)
    _ = state.sceneChanged(from: .background, to: .inactive, appLocked: true, now: resumeTime)
    #expect(state.locked)

    // App Lock is still covering the app when the scene becomes active: do not overlap Face ID.
    let activeWhileAppLocked = state.sceneChanged(
      from: .inactive, to: .active, appLocked: true, now: resumeTime.addingTimeInterval(0.1))
    #expect(!activeWhileAppLocked.shouldAutoUnlock)
    #expect(state.beginUnlock(automatic: true) == nil)

    // App Lock prompts Face ID (active -> inactive), succeeds while still inactive.
    _ = state.sceneChanged(
      from: .active, to: .inactive, appLocked: true, now: resumeTime.addingTimeInterval(0.2))
    let appUnlockedWhileInactive = state.appLockChanged(false)
    #expect(!appUnlockedWhileInactive.shouldAutoUnlock)

    // Once App Lock's Face ID sheet closes and scene returns to active, terminal prompts once.
    let activeAfterAppUnlock = state.sceneChanged(
      from: .inactive, to: .active, appLocked: false, now: resumeTime.addingTimeInterval(0.7))
    #expect(activeAfterAppUnlock.shouldAutoUnlock)
  }

  @Test func staleCancellationAfterBackgroundDoesNotSuppressNextForegroundPrompt() {
    let leftAt = Date(timeIntervalSinceReferenceDate: 12_000)
    let openAt = leftAt.addingTimeInterval(TerminalLockState.awayLimit + 10)
    var state = TerminalLockState()

    _ = state.arrive(storedLeftAt: leftAt, phase: .active, now: openAt)
    let firstAttempt = state.beginUnlock(automatic: true)!
    _ = state.sceneChanged(from: .active, to: .inactive, now: openAt.addingTimeInterval(0.1))

    // User locks the phone while Face ID is up -> app moves to background.
    _ = state.sceneChanged(from: .inactive, to: .background, now: openAt.addingTimeInterval(0.5))

    // Returning to active before the stale system cancellation arrives waits for the old attempt.
    let earlyReturn = state.sceneChanged(
      from: .background, to: .active, now: openAt.addingTimeInterval(2))
    #expect(!earlyReturn.shouldAutoUnlock)

    // When the stale cancellation finally finishes, it must NOT mark declined and should trigger
    // a fresh prompt immediately because the user is already active in the foreground.
    let staleFinished = state.finishUnlock(attempt: firstAttempt, outcome: .cancelled)
    #expect(state.locked)
    #expect(!state.declined)
    #expect(!state.unlocking)
    #expect(staleFinished.shouldAutoUnlock)
  }

  @Test func leavingNonTerminalSurfaceWithoutArrivingPreservesPersistedTimestamp() {
    let oldLeftAt = Date(timeIntervalSinceReferenceDate: 13_000)
    let openAt = oldLeftAt.addingTimeInterval(TerminalLockState.awayLimit + 10)
    var state = TerminalLockState()

    // Viewing only a device tab (never arriving at a terminal) ignores scene changes and leave().
    let bg = state.sceneChanged(from: .active, to: .background, now: openAt)
    #expect(bg.persistence == .unchanged)
    let left = state.leave(now: openAt.addingTimeInterval(20))
    #expect(left.persistence == .unchanged)

    // Switching to a terminal tab later still enforces the original away timestamp.
    let switchToTerminal = state.arrive(
      storedLeftAt: oldLeftAt, phase: .active, now: openAt.addingTimeInterval(25))
    #expect(state.locked)
    #expect(switchToTerminal.shouldAutoUnlock)
  }
}
