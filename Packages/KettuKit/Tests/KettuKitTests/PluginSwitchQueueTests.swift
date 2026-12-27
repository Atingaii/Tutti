import KettuKit
import Testing

@Suite("PluginSwitchQueue")
struct PluginSwitchQueueTests {
  @Test("Rapid toggles keep both changes and send serially")
  func coalescesRapidToggles() {
    var queue = PluginSwitchQueue<[String]>()
    let started1 = queue.enqueue(stored: [], next: ["permission"])
    #expect(started1)
    #expect(queue.effective([]) == ["permission"])
    let step1 = queue.nextStep()
    #expect(step1 == .send(["permission"]))

    // Second toggle arrives while first request is still in flight.
    let started2 = queue.enqueue(stored: [], next: ["permission", "turnEnded"])
    #expect(!started2)
    #expect(queue.effective([]) == ["permission", "turnEnded"])

    // First request succeeds.
    queue.markSaved(["permission"])
    let step2 = queue.nextStep()
    #expect(step2 == .send(["permission", "turnEnded"]))

    // Second request succeeds and finishes cleanly.
    queue.markSaved(["permission", "turnEnded"])
    let step3 = queue.nextStep()
    #expect(step3 == .done)
    queue.finish(error: nil)
    #expect(!queue.running)
    #expect(queue.pending == nil)
    #expect(queue.error == nil)
    #expect(queue.effective(["permission", "turnEnded"]) == ["permission", "turnEnded"])
  }

  @Test("Toggling back while in flight settles after failure and sends after success")
  func toggleBackWhileInFlight() {
    // Case 1: first request fails after user already reverted to baseline.
    var failing = PluginSwitchQueue<[String]>()
    let failStart = failing.enqueue(stored: [], next: ["permission"])
    #expect(failStart)
    let failStep1 = failing.nextStep()
    #expect(failStep1 == .send(["permission"]))
    let failRevert = failing.enqueue(stored: [], next: [])
    #expect(!failRevert)
    // First request failed so markSaved is not called.
    let failStep2 = failing.nextStep()
    #expect(failStep2 == .settled)
    failing.finish(error: nil)
    #expect(failing.error == nil)
    #expect(failing.effective([]) == [])

    // Case 2: first request succeeded, so queue sends the revert.
    var succeeding = PluginSwitchQueue<[String]>()
    let okStart = succeeding.enqueue(stored: [], next: ["permission"])
    #expect(okStart)
    let okStep1 = succeeding.nextStep()
    #expect(okStep1 == .send(["permission"]))
    let okRevert = succeeding.enqueue(stored: [], next: [])
    #expect(!okRevert)
    succeeding.markSaved(["permission"])
    let okStep2 = succeeding.nextStep()
    #expect(okStep2 == .send([]))
    succeeding.markSaved([])
    let okStep3 = succeeding.nextStep()
    #expect(okStep3 == .done)
    succeeding.finish(error: nil)
    #expect(succeeding.effective([]) == [])
  }

  @Test("Failure reverts effective state to last confirmed value and keeps reason")
  func failureRevertsToConfirmed() {
    var queue = PluginSwitchQueue<MarketAgents>()
    let started = queue.enqueue(stored: .all, next: .some(["codex"]))
    #expect(started)
    let step1 = queue.nextStep()
    #expect(step1 == .send(.some(["codex"])))
    let queued = queue.enqueue(stored: .all, next: .some([]))
    #expect(!queued)

    // First save succeeds; second save fails.
    queue.markSaved(.some(["codex"]))
    let step2 = queue.nextStep()
    #expect(step2 == .send(.some([])))
    let step3 = queue.nextStep()
    #expect(step3 == .done)
    queue.finish(error: "Offline")

    #expect(queue.error == "Offline")
    #expect(queue.effective(.some(["codex"])) == .some(["codex"]))

    // Selecting the already-stored value clears the stale error without sending.
    let noop = queue.enqueue(stored: .some(["codex"]), next: .some(["codex"]))
    #expect(!noop)
    #expect(queue.error == nil)
  }

  @Test("Channel kind normalization deduplicates and preserves unknown kinds")
  func normalizesChannelKinds() {
    let result = PluginSwitchQueue<[String]>.normalizeChannelKinds([
      "zeta", "planLimits", "permission", "permission", "alpha",
    ])
    #expect(result == ["permission", "planLimits", "alpha", "zeta"])
  }

  @Test("Toggling a known channel kind preserves unknown kinds from newer hosts")
  func togglingChannelKindPreservesUnknownKinds() {
    let added = PluginSwitchQueue<[String]>.togglingChannelKind(
      "permission", on: true, in: ["futureEvent", "turnEnded"])
    #expect(added == ["permission", "turnEnded", "futureEvent"])

    let removed = PluginSwitchQueue<[String]>.togglingChannelKind(
      "turnEnded", on: false, in: added)
    #expect(removed == ["permission", "futureEvent"])
  }

  @Test("Failure after drawer closes returns a toast message and leaves no stale queue error")
  func failureAfterDrawerClosesSurfacesToast() {
    var queue = PluginSwitchQueue<MarketAgents>()
    let started = queue.enqueue(stored: .all, next: .some(["codex"]))
    #expect(started)
    let step1 = queue.nextStep()
    #expect(step1 == .send(.some(["codex"])))
    let step2 = queue.nextStep()
    #expect(step2 == .done)

    let toast = queue.finish(error: "Offline", keepingErrorInQueue: false)
    #expect(toast == "Offline")
    #expect(queue.error == nil)
    #expect(!queue.running)
    #expect(queue.effective(.all) == .all)
  }
}
