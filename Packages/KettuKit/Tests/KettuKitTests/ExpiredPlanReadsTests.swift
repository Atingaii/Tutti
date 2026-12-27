import Foundation
import Synchronization
import Testing

@testable import KettuKit

private final class UsageRefreshChannel: HostChannel {
  private let handler: @Sendable (String, JSONValue) throws -> JSONValue
  private let calls = Mutex<[(method: String, params: JSONValue)]>([])

  init(_ handler: @escaping @Sendable (String, JSONValue) throws -> JSONValue) {
    self.handler = handler
  }

  var recorded: [(method: String, params: JSONValue)] { calls.withLock { $0 } }

  func request(_ method: String, _ params: JSONValue) async throws -> JSONValue {
    calls.withLock { $0.append((method, params)) }
    return try handler(method, params)
  }

  func messages() -> AsyncStream<ChannelMessage> { AsyncStream { $0.finish() } }
}

private func limit(_ window: String, used: Double? = 40, resetsAt: Double?, observedAt: Double) -> PlanLimit {
  PlanLimit(
    window: window, label: window, usedPercent: used, resetsAt: resetsAt, state: .ok, observedAt: observedAt)
}

private func card(_ limits: [PlanLimit], reachable: Bool = true, now: Double = 1000) -> ExpiredPlanReads.Card? {
  ExpiredPlanReads.Card(key: "account:a", limits: limits, reachable: reachable, now: now)
}

@Test func onlyAWindowReadBeforeItsResetHasExpired() {
  #expect(card([limit("5h", resetsAt: 1000, observedAt: 500)]) != nil)
  #expect(card([limit("5h", resetsAt: 1001, observedAt: 500)]) == nil)
  #expect(card([limit("5h", resetsAt: 900, observedAt: 900)]) == nil)
  #expect(card([limit("5h", resetsAt: nil, observedAt: 500)]) == nil)
  #expect(card([limit("5h", used: nil, resetsAt: 900, observedAt: 500)]) == nil)
}

@Test func anExpiredResetIsAskedOnceUntilItChanges() throws {
  var reads = ExpiredPlanReads()
  let first = try #require(card([limit("5h", resetsAt: 900, observedAt: 500)]))
  #expect(reads.due([first]) == ["account:a"])
  // The computer answered with the same old reading.
  #expect(reads.due([first]).isEmpty)

  let next = try #require(card([limit("5h", resetsAt: 1900, observedAt: 950)], now: 2000))
  #expect(reads.due([next]) == ["account:a"])

  // Read again: nothing has expired, so the same reset counts anew.
  #expect(reads.due([]).isEmpty)
  #expect(reads.due([next]) == ["account:a"])
}

@Test func aCardOutOfReachIsAskedOnceItCanBe() throws {
  var reads = ExpiredPlanReads()
  let window = limit("5h", resetsAt: 900, observedAt: 500)
  let away = try #require(card([window], reachable: false))
  let back = try #require(card([window]))
  #expect(reads.due([away]).isEmpty)
  #expect(reads.due([back]) == ["account:a"])
  // A drop and a reconnect do not ask again.
  #expect(reads.due([away]).isEmpty)
  #expect(reads.due([back]).isEmpty)
}

@Test func quietReadFinishingFirstDoesNotClearForcedReadingState() {
  var tracker = PlanLimitReadTracker()
  let quietKeys = tracker.start(["account:a"], force: false, quiet: true)
  #expect(quietKeys == ["account:a"])
  #expect(tracker.states["account:a"] == nil)

  // A user-triggered forced refresh overlaps the quiet read.
  let forcedKeys = tracker.start(["account:a"], force: true, quiet: false)
  #expect(forcedKeys == ["account:a"])
  #expect(tracker.states["account:a"] == .reading)

  // The quiet read returns early from cooldown; the forced refresh must keep showing .reading.
  tracker.finish("account:a", ok: true, quiet: true, cancelled: false)
  #expect(tracker.states["account:a"] == .reading)
  #expect(tracker.isAsking("account:a"))

  // Once the forced refresh finishes, .reading clears.
  tracker.finish("account:a", ok: true, quiet: false, cancelled: false)
  #expect(tracker.states["account:a"] == nil)
  #expect(!tracker.isAsking("account:a"))
}

@Test func overlappingVisibleReadsWaitForLastVisibleReadToFinish() {
  var tracker = PlanLimitReadTracker()
  let first = tracker.start(["account:a"], force: true, quiet: false)
  let second = tracker.start(["account:a"], force: true, quiet: false)
  #expect(first == ["account:a"])
  #expect(second == ["account:a"])
  tracker.finish("account:a", ok: true, quiet: false, cancelled: false)
  #expect(tracker.states["account:a"] == .reading)
  tracker.finish("account:a", ok: false, quiet: false, cancelled: false)
  #expect(tracker.states["account:a"] == .failed)
  // A subsequent quiet read that succeeds clears the failure state.
  let quietRetry = tracker.start(["account:a"], force: false, quiet: true)
  #expect(quietRetry == ["account:a"])
  tracker.finish("account:a", ok: true, quiet: true, cancelled: false)
  #expect(tracker.states["account:a"] == nil)
}

@Test func refreshLimitsSendsForceAndFallsBackWhenOlderHostRejectsForce() async throws {
  let modern = UsageRefreshChannel { _, _ in .null }
  try await HostClient(channel: modern).refreshLimits("codex", force: true)
  try await HostClient(channel: modern).refreshLimits("claude-code")
  #expect(modern.recorded.count == 2)
  #expect(modern.recorded[0].method == "agents.refreshLimits")
  #expect(modern.recorded[0].params == ["agentId": "codex", "force": true])
  #expect(modern.recorded[1].params == ["agentId": "claude-code"])

  let legacy = UsageRefreshChannel { _, params in
    if params["force"] != nil {
      throw HostRequestError(code: "invalid_params", message: "Unexpected field force")
    }
    return .null
  }
  try await HostClient(channel: legacy).refreshLimits("codex", force: true)
  #expect(legacy.recorded.count == 2)
  #expect(legacy.recorded[0].params == ["agentId": "codex", "force": true])
  #expect(legacy.recorded[1].params == ["agentId": "codex"])

  let offline = UsageRefreshChannel { _, _ in
    throw HostRequestError(code: "offline", message: "The host is offline.")
  }
  await #expect(throws: HostRequestError(code: "offline", message: "The host is offline.")) {
    try await HostClient(channel: offline).refreshLimits("codex", force: true)
  }
  #expect(offline.recorded.count == 1)
}

@Test func refreshExternalQuotasFallsBackWhenOlderHostRejectsForce() async throws {
  let legacy = UsageRefreshChannel { _, params in
    if params["force"] != nil {
      throw HostRequestError(code: "invalid_params", message: "Unexpected field force")
    }
    return ["sources": [], "cards": []]
  }
  let quotas = try await HostClient(channel: legacy).refreshExternalQuotas()
  #expect(quotas != nil)
  #expect(legacy.recorded.count == 2)
  #expect(legacy.recorded[0].params == ["force": true])
  #expect(legacy.recorded[1].params == .null)
}

@Test func automaticRefreshThrottlesImmediateRepeatWhileManualRunsImmediately() {
  var tracker = PlanLimitReadTracker(autoCooldown: 15)
  #expect(tracker.start(["account:a", "account:a"], force: false, quiet: true, now: 100) == ["account:a"])
  // Concurrent automatic refresh for the same account coalesces while a different account runs.
  #expect(tracker.start(["account:a", "account:b"], force: false, quiet: true, now: 100.5) == ["account:b"])
  tracker.finish("account:a", ok: true, quiet: true, cancelled: false, now: 101)
  tracker.finish("account:b", ok: true, quiet: true, cancelled: false, now: 101)

  // Within cooldown, automatic repeats for the same account are skipped.
  #expect(tracker.start(["account:a"], force: false, quiet: true, now: 110).isEmpty)
  #expect(tracker.start(["account:a"], force: false, quiet: false, now: 115.9).isEmpty)

  // Expired reset reads bypass cooldown once nothing is in flight, but still coalesce when in flight.
  #expect(tracker.start(["account:a"], force: false, quiet: true, bypassCooldown: true, now: 112) == ["account:a"])
  #expect(tracker.start(["account:a"], force: false, quiet: true, bypassCooldown: true, now: 112.1).isEmpty)
  tracker.finish("account:a", ok: true, quiet: true, cancelled: false, now: 113)

  // A manual refresh never coalesces or waits for cooldown.
  #expect(tracker.start(["account:a"], force: true, quiet: false, now: 114) == ["account:a"])
  #expect(tracker.start(["account:a"], force: true, quiet: false, now: 114.1) == ["account:a"])
  tracker.finish("account:a", ok: true, quiet: false, cancelled: false, now: 114.5)
  tracker.finish("account:a", ok: true, quiet: false, cancelled: false, now: 115)

  // Once cooldown elapses after the latest success, automatic refreshes resume.
  #expect(tracker.start(["account:a"], force: false, quiet: true, now: 129.9).isEmpty)
  #expect(tracker.start(["account:a"], force: false, quiet: true, now: 130) == ["account:a"])
  // A cancelled read that did not succeed does not reset cooldown or leave a failure state.
  tracker.finish("account:a", ok: false, quiet: true, cancelled: true, now: 130.2)
  #expect(tracker.start(["account:a"], force: false, quiet: true, now: 130.5) == ["account:a"])
  tracker.finish("account:a", ok: true, quiet: true, cancelled: false, now: 131)

  // Clock moving backward does not permanently freeze automatic refreshes.
  #expect(tracker.start(["account:a"], force: false, quiet: false, now: 50) == ["account:a"])
  tracker.finish("account:a", ok: false, quiet: false, cancelled: false, now: 51)
  #expect(tracker.states["account:a"] == .failed)
  // Leaving the page drops stale failures without clearing an active read or cooldown.
  #expect(tracker.start(["account:c"], force: true, quiet: false, now: 51) == ["account:c"])
  tracker.clearFailures()
  #expect(tracker.states["account:a"] == nil)
  #expect(tracker.states["account:c"] == .reading)
  tracker.finish("account:c", ok: true, quiet: false, cancelled: false, now: 52)
}
