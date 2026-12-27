import Testing

@testable import KettuKit

@Suite struct SessionEscapePolicyTests {
  @Test func shortcutEnablementFollowsScreenActivityDimmingAndWorkState() {
    #expect(
      SessionEscapePolicy.isShortcutEnabled(
        isActiveScreen: true, isDimmed: false, status: .running, hasWaitingRequest: false))
    #expect(
      SessionEscapePolicy.isShortcutEnabled(
        isActiveScreen: true, isDimmed: false, status: .awaitingPermission, hasWaitingRequest: true))
    #expect(
      SessionEscapePolicy.isShortcutEnabled(
        isActiveScreen: true, isDimmed: false, status: .ready, hasWaitingRequest: true))
    #expect(
      !SessionEscapePolicy.isShortcutEnabled(
        isActiveScreen: true, isDimmed: false, status: .ready, hasWaitingRequest: false))
    #expect(
      !SessionEscapePolicy.isShortcutEnabled(
        isActiveScreen: false, isDimmed: false, status: .running, hasWaitingRequest: true))
    #expect(
      !SessionEscapePolicy.isShortcutEnabled(
        isActiveScreen: true, isDimmed: true, status: .running, hasWaitingRequest: true))
  }

  @Test func presentedCoverTakesPrecedenceOverEverythingAndDismissesNonDimmedPopovers() {
    let popover = SessionEscapePolicy.State(
      status: .awaitingPermission,
      hasPresentedCover: true,
      canDismissPresented: true,
      isPopMenuOpen: true,
      isHistoryOpen: true,
      isFinding: true,
      hasDrawer: true,
      hasWaitingRequest: true,
      canDenyWaitingRequest: true
    )
    #expect(SessionEscapePolicy.resolve(popover) == .dismissPresented)

    var modal = popover
    modal.canDismissPresented = false
    #expect(SessionEscapePolicy.resolve(modal) == .ignore)
  }

  @Test func closesInSessionOverlaysInOrderBeforeActingOnRequestsOrTurn() {
    var state = SessionEscapePolicy.State(
      status: .running,
      isPopMenuOpen: true,
      isHistoryOpen: true,
      isFinding: true,
      hasDrawer: true,
      hasWaitingRequest: true,
      canDenyWaitingRequest: true
    )
    #expect(SessionEscapePolicy.resolve(state) == .closePopMenu)

    state.isPopMenuOpen = false
    #expect(SessionEscapePolicy.resolve(state) == .closeHistory)

    state.isHistoryOpen = false
    #expect(SessionEscapePolicy.resolve(state) == .closeFind)

    state.isFinding = false
    #expect(SessionEscapePolicy.resolve(state) == .closeDrawer)

    state.hasDrawer = false
    #expect(SessionEscapePolicy.resolve(state) == .denyWaitingRequest)
  }

  @Test func waitingRequestOnlyDeniesRequestAndNeverStopsTheTurn() {
    let awaiting = SessionEscapePolicy.State(
      status: .awaitingPermission,
      hasWaitingRequest: true,
      canDenyWaitingRequest: true
    )
    #expect(SessionEscapePolicy.resolve(awaiting) == .denyWaitingRequest)

    // Even while status is `.running`, a blocking waiting request is denied instead of stopping the turn.
    let runningWithRequest = SessionEscapePolicy.State(
      status: .running,
      hasWaitingRequest: true,
      canDenyWaitingRequest: true
    )
    #expect(SessionEscapePolicy.resolve(runningWithRequest) == .denyWaitingRequest)

    // Ready session with a waiting request (such as a workflow suggestion card) still declines only the card.
    let readyWithRequest = SessionEscapePolicy.State(
      status: .ready,
      hasWaitingRequest: true,
      canDenyWaitingRequest: true
    )
    #expect(SessionEscapePolicy.resolve(readyWithRequest) == .denyWaitingRequest)

    // When awaiting permission but the request cannot be declined (not loaded, offline, question/decision, or watch-only),
    // never fall through to stopping the turn.
    let awaitingUnloaded = SessionEscapePolicy.State(
      status: .awaitingPermission,
      hasWaitingRequest: false,
      canDenyWaitingRequest: false
    )
    #expect(SessionEscapePolicy.resolve(awaitingUnloaded) == .ignore)

    let awaitingWithNonDeclinable = SessionEscapePolicy.State(
      status: .awaitingPermission,
      hasWaitingRequest: true,
      canDenyWaitingRequest: false
    )
    #expect(SessionEscapePolicy.resolve(awaitingWithNonDeclinable) == .ignore)

    // While composing a non-empty draft in the composer, do not silently deny the waiting request behind it.
    var drafting = awaiting
    drafting.hasActiveComposerDraft = true
    #expect(SessionEscapePolicy.resolve(drafting) == .ignore)
  }

  @Test func stopsRunningTurnOnlyWhenNoRequestIsWaiting() {
    #expect(SessionEscapePolicy.resolve(.init(status: .running)) == .stopTurn)
    #expect(SessionEscapePolicy.resolve(.init(status: .ready)) == .ignore)
    #expect(SessionEscapePolicy.resolve(.init(status: .starting)) == .ignore)
    #expect(SessionEscapePolicy.resolve(.init(status: .failed)) == .ignore)
    #expect(SessionEscapePolicy.resolve(.init(status: .closed)) == .ignore)
    #expect(SessionEscapePolicy.resolve(.init(status: nil)) == .ignore)
  }

  @Test func selectsDeclineOptionForPermissionsPlansAndElicitations() {
    let allow = PendingPermission.Option(id: "allow", name: "Allow once", kind: .allowOnce)
    let rejectAlways = PendingPermission.Option(id: "reject-always", name: "Always deny", kind: .rejectAlways)
    let rejectOnce = PendingPermission.Option(id: "reject-once", name: "Deny", kind: .rejectOnce)
    let keepPlanning = PendingPermission.Option(id: "keep", name: "Keep planning", kind: .rejectOnce, note: true)

    #expect(SessionEscapePolicy.declineOption(in: [allow, rejectAlways, rejectOnce])?.id == "reject-once")
    #expect(SessionEscapePolicy.declineOption(in: [allow, rejectAlways])?.id == "reject-always")
    #expect(SessionEscapePolicy.declineOption(in: [allow]) == nil)
    #expect(
      SessionEscapePolicy.declineOption(in: [allow, rejectAlways, keepPlanning], preferNote: true)?.id == "keep")
    #expect(
      SessionEscapePolicy.declineOption(in: [allow, rejectAlways, rejectOnce], preferNote: true)?.id == "reject-once")
  }
}
