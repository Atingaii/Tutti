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

  @Test func disablingAppLockRequiresConfirmedBiometricOutcome() {
    #expect(AppLockState.canDisable(confirmation: .confirmed))
    #expect(!AppLockState.canDisable(confirmation: .cancelled))
    #expect(!AppLockState.canDisable(confirmation: .failed("Biometry failed")))
  }

  @Test func multiSceneLocksAndCoversEveryConnectedWindowAndNewlyConnectedWindow() {
    var coordinator = MultiSceneAppLockState<String>(isEnabled: true, locked: false)
    _ = coordinator.setGuardsMain(true)
    _ = coordinator.connect(scene: "w1", phase: .active, isEnabled: true, delaySeconds: 0)
    _ = coordinator.connect(scene: "w2", phase: .active, isEnabled: true, delaySeconds: 0)
    #expect(coordinator.coversByScene == ["w1": .clear, "w2": .clear])

    // Both Split View windows leave for the background: w1 blurs first so its App Switcher
    // snapshot stays private, then once both are backgrounded the app locks and covers both.
    _ = coordinator.scenePhaseChanged(scene: "w1", to: .inactive, isEnabled: true, delaySeconds: 0)
    _ = coordinator.scenePhaseChanged(scene: "w2", to: .inactive, isEnabled: true, delaySeconds: 0)
    let firstBackground = coordinator.scenePhaseChanged(scene: "w1", to: .background, isEnabled: true, delaySeconds: 0)
    #expect(firstBackground.coversByScene == ["w1": .blurred, "w2": .clear])
    #expect(!coordinator.lock.locked)

    let bothBackground = coordinator.scenePhaseChanged(scene: "w2", to: .background, isEnabled: true, delaySeconds: 0)
    #expect(coordinator.lock.locked)
    #expect(bothBackground.coversByScene == ["w1": .locked, "w2": .locked])
    #expect(!bothBackground.animated)

    // Returning both windows keeps both locked and triggers auto-unlock once on the first active
    // scene without letting the second scene cancel or suppress the prompt.
    _ = coordinator.scenePhaseChanged(scene: "w1", to: .inactive, isEnabled: true, delaySeconds: 0)
    _ = coordinator.scenePhaseChanged(scene: "w2", to: .inactive, isEnabled: true, delaySeconds: 0)
    let firstActive = coordinator.scenePhaseChanged(scene: "w1", to: .active, isEnabled: true, delaySeconds: 0)
    #expect(firstActive.coversByScene == ["w1": .locked, "w2": .locked])
    #expect(firstActive.shouldAutoUnlock)

    let secondActive = coordinator.scenePhaseChanged(scene: "w2", to: .active, isEnabled: true, delaySeconds: 0)
    #expect(secondActive.coversByScene == ["w1": .locked, "w2": .locked])
    #expect(!secondActive.shouldAutoUnlock)

    // Opening a third window while locked immediately attaches a locked cover to it too.
    let thirdConnected = coordinator.connect(scene: "w3", phase: .inactive, isEnabled: true, delaySeconds: 0)
    #expect(thirdConnected.coversByScene == ["w1": .locked, "w2": .locked, "w3": .locked])
    #expect(!thirdConnected.animated)

    // Unlocking clears all connected scenes smoothly together.
    let unlocked = coordinator.didUnlock()
    #expect(!coordinator.lock.locked)
    #expect(unlocked.coversByScene == ["w1": .clear, "w2": .clear, "w3": .clear])
    #expect(unlocked.animated)
  }

  @Test func closingOneCoveredSceneKeepsRemainingSceneCoveredAndResponsive() {
    var coordinator = MultiSceneAppLockState<String>(isEnabled: true, locked: true)
    _ = coordinator.connect(scene: "w1", phase: .active, isEnabled: true, delaySeconds: 0)
    _ = coordinator.connect(scene: "w2", phase: .active, isEnabled: true, delaySeconds: 0)
    let mounted = coordinator.setGuardsMain(true)
    #expect(mounted.coversByScene == ["w1": .locked, "w2": .locked])

    // Closing w1 removes only w1; w2 remains tracked and covered.
    let closedFirst = coordinator.disconnect(scene: "w1", isEnabled: true, delaySeconds: 0)
    #expect(closedFirst.removedScenes == ["w1"])
    #expect(closedFirst.coversByScene == ["w2": .locked])
    #expect(coordinator.lock.locked)

    // Subsequent unlock, background, and foreground events continue covering w2 cleanly.
    let unlocked = coordinator.didUnlock()
    #expect(unlocked.coversByScene == ["w2": .clear])
    #expect(unlocked.animated)

    let reBackground = coordinator.scenePhaseChanged(scene: "w2", to: .background, isEnabled: true, delaySeconds: 0)
    #expect(coordinator.lock.locked)
    #expect(reBackground.coversByScene == ["w2": .locked])

    let reForeground = coordinator.scenePhaseChanged(scene: "w2", to: .active, isEnabled: true, delaySeconds: 0)
    #expect(reForeground.coversByScene == ["w2": .locked])
    #expect(reForeground.shouldAutoUnlock)
  }

  @Test func closingActiveSceneWhileAnotherRemainsActiveDoesNotLockRemainingWindow() {
    var coordinator = MultiSceneAppLockState<String>(isEnabled: true, locked: false)
    _ = coordinator.setGuardsMain(true)
    _ = coordinator.connect(scene: "w1", phase: .active, isEnabled: true, delaySeconds: 0)
    _ = coordinator.connect(scene: "w2", phase: .active, isEnabled: true, delaySeconds: 0)

    // User closes w1 while still working in w2: w1 blurs on background then disconnects, while w2
    // stays clear and unlocked.
    let w1Bg = coordinator.scenePhaseChanged(scene: "w1", to: .background, isEnabled: true, delaySeconds: 0)
    #expect(!coordinator.lock.locked)
    #expect(w1Bg.coversByScene == ["w1": .blurred, "w2": .clear])

    let w1Closed = coordinator.disconnect(scene: "w1", isEnabled: true, delaySeconds: 0)
    #expect(!coordinator.lock.locked)
    #expect(w1Closed.removedScenes == ["w1"])
    #expect(w1Closed.coversByScene == ["w2": .clear])
    #expect(coordinator.aggregatePhase == .active)
  }

  @Test func closingLastActiveSceneWhileSecondIsBackgroundedEngagesAppLock() {
    var coordinator = MultiSceneAppLockState<String>(isEnabled: true, locked: false)
    _ = coordinator.setGuardsMain(true)
    _ = coordinator.connect(scene: "w1", phase: .active, isEnabled: true, delaySeconds: 0)
    _ = coordinator.connect(scene: "w2", phase: .background, isEnabled: true, delaySeconds: 0)
    #expect(coordinator.coversByScene == ["w1": .clear, "w2": .blurred])

    // Closing the only active scene drops the aggregate phase to .background and locks w2.
    let w1Closed = coordinator.disconnect(scene: "w1", isEnabled: true, delaySeconds: 0)
    #expect(coordinator.lock.locked)
    #expect(w1Closed.removedScenes == ["w1"])
    #expect(w1Closed.coversByScene == ["w2": .locked])
    #expect(coordinator.aggregatePhase == .background)
  }

  @Test func reconcileRegistersNewScenesAndPrunesVanishedScenes() {
    var coordinator = MultiSceneAppLockState<String>(isEnabled: true, locked: true)
    _ = coordinator.setGuardsMain(true)

    let initial = coordinator.reconcile(
      connectedScenes: ["w1": .inactive, "w2": .inactive],
      isEnabled: true,
      delaySeconds: 0
    )
    #expect(initial.coversByScene == ["w1": .locked, "w2": .locked])
    #expect(initial.removedScenes.isEmpty)

    // If w1 vanished without a disconnect notification and w3 appeared, reconcile updates both.
    let synced = coordinator.reconcile(
      connectedScenes: ["w2": .active, "w3": .inactive],
      isEnabled: true,
      delaySeconds: 0
    )
    #expect(synced.removedScenes == ["w1"])
    #expect(synced.coversByScene == ["w2": .locked, "w3": .locked])
  }

  @Test func backgroundIntentGatingRequiresConfirmationUnlessUnlockedInForeground() {
    // Disabled App Lock never requires extra confirmation.
    #expect(!AppLockState.backgroundIntentRequiresConfirmation(isEnabled: false, state: nil))
    let lockedState = AppLockState(isEnabled: true, locked: true)
    #expect(!AppLockState.backgroundIntentRequiresConfirmation(isEnabled: false, state: lockedState))

    // Cold background wake (app == nil) with App Lock enabled must require confirmation.
    #expect(AppLockState.backgroundIntentRequiresConfirmation(isEnabled: true, state: nil))

    // Welcome/unmounted main UI with App Lock enabled must require confirmation.
    let unmountedUnlocked = AppLockState(isEnabled: true, locked: false)
    #expect(AppLockState.backgroundIntentRequiresConfirmation(isEnabled: true, state: unmountedUnlocked))

    // Locked foreground or background state must require confirmation.
    var lockedMain = AppLockState(isEnabled: true, locked: true)
    _ = lockedMain.setGuardsMain(true)
    #expect(AppLockState.backgroundIntentRequiresConfirmation(isEnabled: true, state: lockedMain))

    // Unlocked but backgrounded (even within a positive lock delay) must require confirmation.
    let start = Date(timeIntervalSinceReferenceDate: 10_000)
    var backgroundedWithDelay = AppLockState(isEnabled: true, locked: false)
    _ = backgroundedWithDelay.setGuardsMain(true)
    _ = backgroundedWithDelay.sceneChanged(
      from: .active, to: .background, isEnabled: true, delaySeconds: 300, now: start)
    #expect(!backgroundedWithDelay.locked)
    #expect(AppLockState.backgroundIntentRequiresConfirmation(isEnabled: true, state: backgroundedWithDelay))

    // Mid-resume with pending leftAt must still require confirmation.
    _ = backgroundedWithDelay.sceneChanged(
      from: .background, to: .inactive, isEnabled: true, delaySeconds: 300, now: start.addingTimeInterval(10))
    #expect(backgroundedWithDelay.leftAt != nil)
    #expect(AppLockState.backgroundIntentRequiresConfirmation(isEnabled: true, state: backgroundedWithDelay))

    // Actively unlocked in foreground (or transient Siri .inactive overlay with no pending leave)
    // does not double-prompt.
    var unlockedActive = AppLockState(isEnabled: true, locked: false)
    _ = unlockedActive.setGuardsMain(true)
    #expect(!AppLockState.backgroundIntentRequiresConfirmation(isEnabled: true, state: unlockedActive))

    _ = unlockedActive.sceneChanged(from: .active, to: .inactive, isEnabled: true, delaySeconds: 0)
    #expect(!AppLockState.backgroundIntentRequiresConfirmation(isEnabled: true, state: unlockedActive))
  }

  @Test func performBackgroundIntentBlocksActionWhenCancelledOrFailedAndRunsWhenConfirmed() async throws {
    // Cold wake (state == nil), App Lock enabled, cancelled -> throws .locked and never runs action.
    var ranOnCancel = false
    var confirmCalls = 0
    await #expect(throws: AppLockState.IntentError.locked) {
      try await AppLockState.performBackgroundIntent(
        isEnabled: true,
        state: nil,
        confirm: {
          confirmCalls += 1
          return .cancelled
        },
        action: {
          ranOnCancel = true
          return "secret"
        }
      )
    }
    #expect(confirmCalls == 1)
    #expect(!ranOnCancel)

    // Cold wake, App Lock enabled, biometric failure (e.g. non-interactive automation) -> fails closed.
    var ranOnFailure = false
    await #expect(throws: AppLockState.IntentError.locked) {
      try await AppLockState.performBackgroundIntent(
        isEnabled: true,
        state: nil,
        confirm: { .failed("Interaction is not allowed.") },
        action: {
          ranOnFailure = true
          return "secret"
        }
      )
    }
    #expect(!ranOnFailure)

    // Cold wake, App Lock enabled, confirmed -> executes action and returns its result.
    var ranOnConfirm = false
    let result = try await AppLockState.performBackgroundIntent(
      isEnabled: true,
      state: nil,
      confirm: { .confirmed },
      action: {
        ranOnConfirm = true
        return "allowed"
      }
    )
    #expect(ranOnConfirm)
    #expect(result == "allowed")

    // App Lock disabled -> executes directly without invoking confirm.
    var confirmedWhenDisabled = false
    let directResult = try await AppLockState.performBackgroundIntent(
      isEnabled: false,
      state: nil,
      confirm: {
        confirmedWhenDisabled = true
        return .cancelled
      },
      action: { "open" }
    )
    #expect(!confirmedWhenDisabled)
    #expect(directResult == "open")
  }
}
