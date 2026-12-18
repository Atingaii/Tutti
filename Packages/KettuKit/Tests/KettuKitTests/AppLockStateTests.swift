import Foundation
import KettuKit
import Testing

@Suite("AppLockState")
struct AppLockStateTests {
  @Test func transientInactiveDoesNotBlurCover() {
    var state = AppLockState(isEnabled: true, locked: false)
    _ = state.setGuardsMain(true)
    #expect(state.cover == .clear)

    // Pulling down Control Center or Notification Center transitions active -> inactive -> active.
    let toInactive = state.sceneChanged(from: .active, to: .inactive, isEnabled: true, delaySeconds: 60)
    #expect(toInactive.cover == .clear)
    #expect(!toInactive.animated)
    #expect(!toInactive.shouldAutoUnlock)
    #expect(!state.locked)

    let backToActive = state.sceneChanged(from: .inactive, to: .active, isEnabled: true, delaySeconds: 60)
    #expect(backToActive.cover == .clear)
    #expect(!backToActive.animated)
    #expect(!backToActive.shouldAutoUnlock)
    #expect(!state.locked)
  }

  @Test func transientInactiveWithZeroDelayDoesNotBlurOrLock() {
    var state = AppLockState(isEnabled: true, locked: false)
    _ = state.setGuardsMain(true)

    let toInactive = state.sceneChanged(from: .active, to: .inactive, isEnabled: true, delaySeconds: 0)
    #expect(toInactive.cover == .clear)
    #expect(!state.locked)

    let backToActive = state.sceneChanged(from: .inactive, to: .active, isEnabled: true, delaySeconds: 0)
    #expect(backToActive.cover == .clear)
    #expect(!state.locked)
  }

  @Test func enteringBackgroundBlursImmediatelyAndReturningWithinTimeoutClearsImmediately() {
    let start = Date(timeIntervalSinceReferenceDate: 1_000)
    var state = AppLockState(isEnabled: true, locked: false)
    _ = state.setGuardsMain(true)

    // Transitioning active -> inactive -> background only covers on background.
    let inactive = state.sceneChanged(from: .active, to: .inactive, isEnabled: true, delaySeconds: 60, now: start)
    #expect(inactive.cover == .clear)

    let background = state.sceneChanged(
      from: .inactive, to: .background, isEnabled: true, delaySeconds: 60, now: start)
    #expect(background.cover == .blurred)
    #expect(!background.animated)
    #expect(!state.locked)
    #expect(state.leftAt == start)

    // Returning within timeout clears the blur immediately with no lingering fade-out animation.
    let resumeInactive = state.sceneChanged(
      from: .background, to: .inactive, isEnabled: true, delaySeconds: 60, now: start.addingTimeInterval(15))
    #expect(resumeInactive.cover == .clear)
    #expect(!resumeInactive.animated)
    #expect(!state.locked)

    let resumeActive = state.sceneChanged(
      from: .inactive, to: .active, isEnabled: true, delaySeconds: 60, now: start.addingTimeInterval(15.2))
    #expect(resumeActive.cover == .clear)
    #expect(!resumeActive.animated)
    #expect(!resumeActive.shouldAutoUnlock)
    #expect(state.leftAt == nil)
  }

  @Test func directBackgroundToActiveWithinTimeoutClearsImmediately() {
    let start = Date(timeIntervalSinceReferenceDate: 2_000)
    var state = AppLockState(isEnabled: true, locked: false)
    _ = state.setGuardsMain(true)

    let background = state.sceneChanged(
      from: .active, to: .background, isEnabled: true, delaySeconds: 60, now: start)
    #expect(background.cover == .blurred)
    #expect(!background.animated)

    let active = state.sceneChanged(
      from: .background, to: .active, isEnabled: true, delaySeconds: 60, now: start.addingTimeInterval(10))
    #expect(active.cover == .clear)
    #expect(!active.animated)
    #expect(!active.shouldAutoUnlock)
    #expect(!state.locked)
    #expect(state.leftAt == nil)
  }

  @Test func returningPastTimeoutLocksBeforeBecomingVisibleAndAutoUnlocksOnActive() {
    let start = Date(timeIntervalSinceReferenceDate: 3_000)
    var state = AppLockState(isEnabled: true, locked: false)
    _ = state.setGuardsMain(true)

    let background = state.sceneChanged(
      from: .active, to: .background, isEnabled: true, delaySeconds: 60, now: start)
    #expect(background.cover == .blurred)

    // Returning past timeout must lock on .background -> .inactive so no clear frame leaks.
    let resumeInactive = state.sceneChanged(
      from: .background, to: .inactive, isEnabled: true, delaySeconds: 60, now: start.addingTimeInterval(60))
    #expect(state.locked)
    #expect(resumeInactive.cover == .locked)
    #expect(!resumeInactive.animated)
    #expect(!resumeInactive.shouldAutoUnlock)

    let resumeActive = state.sceneChanged(
      from: .inactive, to: .active, isEnabled: true, delaySeconds: 60, now: start.addingTimeInterval(60.2))
    #expect(state.locked)
    #expect(resumeActive.cover == .locked)
    #expect(!resumeActive.animated)
    #expect(resumeActive.shouldAutoUnlock)
  }

  @Test func returningPastTimeoutBetweenInactiveAndActiveStillLocks() {
    let start = Date(timeIntervalSinceReferenceDate: 4_000)
    var state = AppLockState(isEnabled: true, locked: false)
    _ = state.setGuardsMain(true)

    _ = state.sceneChanged(from: .active, to: .background, isEnabled: true, delaySeconds: 60, now: start)

    // Not yet timed out during .inactive; leftAt is preserved until .active.
    let resumeInactive = state.sceneChanged(
      from: .background, to: .inactive, isEnabled: true, delaySeconds: 60, now: start.addingTimeInterval(59))
    #expect(!state.locked)
    #expect(resumeInactive.cover == .clear)
    #expect(state.leftAt == start)

    // Timed out by the time the scene reaches .active.
    let resumeActive = state.sceneChanged(
      from: .inactive, to: .active, isEnabled: true, delaySeconds: 60, now: start.addingTimeInterval(61))
    #expect(state.locked)
    #expect(resumeActive.cover == .locked)
    #expect(!resumeActive.animated)
    #expect(resumeActive.shouldAutoUnlock)
    #expect(state.leftAt == nil)
  }

  @Test func abortedResumeBackToBackgroundPreservesOriginalLeftAt() {
    let start = Date(timeIntervalSinceReferenceDate: 5_000)
    var state = AppLockState(isEnabled: true, locked: false)
    _ = state.setGuardsMain(true)

    _ = state.sceneChanged(from: .active, to: .background, isEnabled: true, delaySeconds: 60, now: start)
    _ = state.sceneChanged(
      from: .background, to: .inactive, isEnabled: true, delaySeconds: 60, now: start.addingTimeInterval(40))
    let backToBg = state.sceneChanged(
      from: .inactive, to: .background, isEnabled: true, delaySeconds: 60, now: start.addingTimeInterval(45))
    #expect(backToBg.cover == .blurred)
    #expect(state.leftAt == start)

    let resume = state.sceneChanged(
      from: .background, to: .inactive, isEnabled: true, delaySeconds: 60, now: start.addingTimeInterval(65))
    #expect(state.locked)
    #expect(resume.cover == .locked)
  }

  @Test func zeroDelayLocksImmediatelyOnBackgroundAndStaysLockedThroughResume() {
    var state = AppLockState(isEnabled: true, locked: false)
    _ = state.setGuardsMain(true)

    let background = state.sceneChanged(from: .inactive, to: .background, isEnabled: true, delaySeconds: 0)
    #expect(state.locked)
    #expect(background.cover == .locked)
    #expect(!background.animated)

    let inactive = state.sceneChanged(from: .background, to: .inactive, isEnabled: true, delaySeconds: 0)
    #expect(inactive.cover == .locked)
    #expect(!inactive.shouldAutoUnlock)

    let active = state.sceneChanged(from: .inactive, to: .active, isEnabled: true, delaySeconds: 0)
    #expect(active.cover == .locked)
    #expect(active.shouldAutoUnlock)
  }

  @Test func coldLaunchLocksAndUnlocksSmoothlyEvenWhileFaceIDSheetCloses() {
    var state = AppLockState(isEnabled: true)
    #expect(state.locked)
    #expect(state.cover == .clear)

    let mounted = state.setGuardsMain(true)
    #expect(mounted.cover == .locked)
    #expect(!mounted.animated)

    // Face ID prompt makes the scene inactive while locked; cover must stay locked.
    let faceIDSheet = state.sceneChanged(from: .active, to: .inactive, isEnabled: true, delaySeconds: 0)
    #expect(faceIDSheet.cover == .locked)

    // Face ID passes while the system sheet is still dismissing (scene still inactive):
    // unlocks immediately with a smooth fade-out and never flashes blurred.
    let unlocked = state.didUnlock()
    #expect(!state.locked)
    #expect(unlocked.cover == .clear)
    #expect(unlocked.animated)

    let afterSheet = state.sceneChanged(from: .inactive, to: .active, isEnabled: true, delaySeconds: 0)
    #expect(afterSheet.cover == .clear)
    #expect(!afterSheet.animated)
  }

  @Test func declinedUnlockSuppressesAutoPromptUntilNextBackground() {
    var state = AppLockState(isEnabled: true)
    _ = state.setGuardsMain(true)

    state.didDeclineUnlock()
    #expect(!state.canUnlock(automatic: true, unlocking: false))
    #expect(state.canUnlock(automatic: false, unlocking: false))

    // Returning from Control Center while declined must not re-prompt automatically.
    _ = state.sceneChanged(from: .active, to: .inactive, isEnabled: true, delaySeconds: 0)
    let active = state.sceneChanged(from: .inactive, to: .active, isEnabled: true, delaySeconds: 0)
    #expect(active.cover == .locked)
    #expect(!active.shouldAutoUnlock)

    // Leaving to background resets declined so returning prompts again.
    _ = state.sceneChanged(from: .active, to: .background, isEnabled: true, delaySeconds: 0)
    let afterBg = state.sceneChanged(from: .background, to: .active, isEnabled: true, delaySeconds: 0)
    #expect(afterBg.cover == .locked)
    #expect(afterBg.shouldAutoUnlock)
  }

  @Test func disablingAppLockClearsCoverAndLockState() {
    var state = AppLockState(isEnabled: true)
    _ = state.setGuardsMain(true)
    #expect(state.cover == .locked)

    let disabled = state.setEnabled(false)
    #expect(!state.locked)
    #expect(disabled.cover == .clear)
    #expect(!disabled.animated)

    let background = state.sceneChanged(from: .active, to: .background, isEnabled: false, delaySeconds: 0)
    #expect(background.cover == .clear)
    #expect(!state.locked)
  }

  @Test func coverAnimationPolicyOnlyAnimatesUnlocking() {
    #expect(AppLockState.shouldAnimateCoverChange(from: .locked, to: .clear, allowAnimation: true))
    #expect(!AppLockState.shouldAnimateCoverChange(from: .locked, to: .clear, allowAnimation: false))
    #expect(!AppLockState.shouldAnimateCoverChange(from: .blurred, to: .clear, allowAnimation: true))
    #expect(!AppLockState.shouldAnimateCoverChange(from: .clear, to: .blurred, allowAnimation: true))
    #expect(!AppLockState.shouldAnimateCoverChange(from: .clear, to: .locked, allowAnimation: true))
    #expect(!AppLockState.shouldAnimateCoverChange(from: .blurred, to: .locked, allowAnimation: true))
  }
}
