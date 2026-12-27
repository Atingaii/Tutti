import Foundation
import Testing

@testable import KettuKit

/// A computer that lists its sessions and answers for their requests, and a phone that shows them.
@MainActor private final class Phone {
  var cache = HostCache()
  /// What the computer would answer now; nil when it does not.
  var waiting: [String: [String]] = [:]
  var answersCalls = true
  var connected = true
  private(set) var shown: [String: [String]] = [:]
  private(set) var reads = 0
  private(set) var failures = 0
  let reader = RequestReader<String, [String]>()
  /// Runs while the computer is asked, before it answers.
  var meanwhile: (() -> Void)?

  /// A change to a session as the computer sends it, with its `updatedAt` as it was.
  func summary(_ id: String, requests: Int, updatedAt: Double = 5) throws {
    cache.apply(.sessionSummary(try Self.summary(id, requests: requests, updatedAt: updatedAt)))
  }

  /// Overview is on screen, so what waits is read where it may have changed.
  func look() async {
    let sources = cache.summaries.values.filter { $0.permissionCount > 0 }.map { summary in
      RequestReader<String, [String]>.Source(
        place: summary.id,
        key: cache.requestRounds.key(summary.id, changedAt: summary.updatedAt, connected: connected),
        connected: connected)
    }
    await reader.refresh(
      sources,
      read: { id in
        self.reads += 1
        let answer = self.answersCalls ? self.waiting[id] : nil
        self.meanwhile?()
        return answer
      },
      take: { id, outcome in
        switch outcome {
        case .read(let requests): self.shown[id] = requests
        case .nothing: self.shown[id] = nil
        case .failed: self.failures += 1
        }
      })
  }

  static func summary(_ id: String, requests: Int, updatedAt: Double) throws -> SessionSummary {
    let json: JSONValue = [
      "id": .string(id), "agentId": "codex", "projectPath": "/tmp/project", "scratch": false, "title": "Title",
      "status": "ready", "attention": requests > 0 ? "permission" : "none", "permissionCount": .int(requests),
      "createdAt": 1, "updatedAt": .double(updatedAt), "parentId": nil, "origin": "user", "description": nil,
      "missing": false, "branch": nil, "pr": nil, "model": nil, "pinnedAt": nil, "archivedAt": nil,
    ]
    return try json.decode()
  }
}

@MainActor @Suite struct RequestReaderTests {
  /// Withdrawn and asked anew while another page was open, which no `updatedAt` tells.
  @Test func showsTheRequestThatTookTheOthersPlaceWhileNobodyLooked() async throws {
    let phone = Phone()
    try phone.summary("s", requests: 1)
    phone.waiting["s"] = ["first"]
    await phone.look()
    #expect(phone.shown["s"] == ["first"])

    try phone.summary("s", requests: 0)
    phone.waiting["s"] = ["second"]
    try phone.summary("s", requests: 1)
    await phone.look()
    #expect(phone.shown["s"] == ["second"])
  }

  /// One of two is answered on another device while Overview stays open.
  @Test func showsWhatIsLeftOnceOneWasAnsweredElsewhere() async throws {
    let phone = Phone()
    try phone.summary("s", requests: 2)
    phone.waiting["s"] = ["test", "status"]
    await phone.look()
    #expect(phone.shown["s"] == ["test", "status"])

    phone.waiting["s"] = ["status"]
    try phone.summary("s", requests: 1)
    await phone.look()
    #expect(phone.shown["s"] == ["status"])
  }

  @Test func readsAgainOnlyWhatMayHaveChanged() async throws {
    let phone = Phone()
    try phone.summary("a", requests: 1)
    try phone.summary("b", requests: 1)
    phone.waiting = ["a": ["one"], "b": ["two"]]
    await phone.look()
    await phone.look()
    #expect(phone.reads == 2)
    try phone.summary("a", requests: 1, updatedAt: 6)
    await phone.look()
    #expect(phone.reads == 3)
    // An answer that came too late, then a new connection.
    phone.cache.requestsMayDiffer("b")
    await phone.look()
    #expect(phone.reads == 4)
    phone.cache.requestsMayDiffer()
    await phone.look()
    #expect(phone.reads == 6)
  }

  @Test func readsAgainAfterTheListCameWithAnotherCount() async throws {
    let phone = Phone()
    try phone.summary("s", requests: 2)
    phone.waiting["s"] = ["test", "status"]
    await phone.look()
    phone.waiting["s"] = ["status"]
    phone.cache.load(
      sessions: [try Phone.summary("s", requests: 1, updatedAt: 5)], projects: [], agents: [], agentOptions: [])
    await phone.look()
    #expect(phone.shown["s"] == ["status"])
  }

  @Test func letsGoOfASessionThatNoLongerWaits() async throws {
    let phone = Phone()
    try phone.summary("s", requests: 1)
    phone.waiting["s"] = ["first"]
    await phone.look()
    try phone.summary("s", requests: 0)
    await phone.look()
    #expect(phone.shown["s"] == nil)
  }

  @Test func keepsWhatIsShownWhenTheComputerDoesNotAnswer() async throws {
    let phone = Phone()
    try phone.summary("s", requests: 1)
    phone.waiting["s"] = ["first"]
    await phone.look()
    phone.cache.requestsMayDiffer()
    phone.answersCalls = false
    await phone.look()
    #expect(phone.failures == 1)
    #expect(phone.shown["s"] == ["first"])
    // The next look asks again, though nothing changed since.
    phone.answersCalls = true
    phone.waiting["s"] = ["second"]
    await phone.look()
    #expect(phone.shown["s"] == ["second"])
  }

  /// The read began before the answer, so it still holds the request that was answered.
  @Test func anAnswerIsNotUndoneByAReadUnderWay() async throws {
    let phone = Phone()
    try phone.summary("s", requests: 2)
    phone.waiting["s"] = ["test", "status"]
    phone.meanwhile = { phone.reader.answered("s") }
    await phone.look()
    #expect(phone.shown["s"] == nil)
    phone.meanwhile = nil
    phone.waiting["s"] = ["status"]
    try phone.summary("s", requests: 1)
    await phone.look()
    #expect(phone.shown["s"] == ["status"])
  }
}

@Suite struct AskSourcePickerTests {
  private func candidate(
    _ hostId: String, _ sessionId: String, changedAt: Double, sortAt: Double? = nil, connected: Bool = true
  ) -> AskSourcePicker.Candidate<String> {
    AskSourcePicker.Candidate(
      ref: "\(hostId)/\(sessionId)", hostId: hostId, sessionId: sessionId,
      changedAt: changedAt, sortAt: sortAt ?? changedAt, connected: connected)
  }

  @Test func skipsOfflineHostEvenWithManyNewerRequests() {
    let offline = (1...31).map { i in
      candidate("offline", "s-\(i)", changedAt: 10_000 + Double(i), connected: false)
    }
    let online = candidate("online", "new", changedAt: 500, connected: true)

    let picked = AskSourcePicker.pick(focused: nil, waiting: offline + [online])
    #expect(picked.map(\.ref) == ["online/new"])
  }

  @Test func ordersNewestFirstAcrossConnectedHostsUsingClockAdjustedTime() {
    // Host A's clock is 10 minutes behind device time; host B's is unshifted.
    let olderRawButNewerLocal = candidate("a", "s1", changedAt: 1_000, sortAt: 601_000)
    let newerRawButOlderLocal = (1...12).map { i in
      candidate("b", "s\(i)", changedAt: 500_000 + Double(i), sortAt: 500_000 + Double(i))
    }

    let picked = AskSourcePicker.pick(focused: nil, waiting: newerRawButOlderLocal + [olderRawButNewerLocal])
    #expect(picked.count == 12)
    #expect(picked.first?.ref == "a/s1")
    // Preserves the raw host timestamp as changedAt for RequestReader keys.
    #expect(picked.first?.changedAt == 1_000)
    #expect(picked.dropFirst().map(\.ref) == (2...12).reversed().map { "b/s\($0)" })
  }

  @Test func keepsFocusedSessionFirstOnlyWhenConnected() {
    let waiting = (1...12).map { i in candidate("b", "s\(i)", changedAt: 1_000 + Double(i)) }
    let focusedOnline = candidate("a", "focus", changedAt: 10, connected: true)

    let pickedOnline = AskSourcePicker.pick(focused: focusedOnline, waiting: waiting)
    #expect(pickedOnline.count == 12)
    #expect(pickedOnline.first?.ref == "a/focus")
    #expect(!pickedOnline.contains { $0.ref == "b/s1" })

    let focusedOffline = candidate("a", "focus", changedAt: 99_999, connected: false)
    let pickedOffline = AskSourcePicker.pick(focused: focusedOffline, waiting: waiting)
    #expect(pickedOffline.count == 12)
    #expect(!pickedOffline.contains { $0.ref == "a/focus" })
    #expect(pickedOffline.last?.ref == "b/s1")
  }

  @Test func fillsRemainingSlotsFromConnectedFallbackWithoutExceedingLimit() {
    let waiting = (1...11).map { i in candidate("a", "w\(i)", changedAt: 100 + Double(i)) }
    let fallback = [
      candidate("offline", "f0", changedAt: 999, connected: false),
      candidate("a", "w11", changedAt: 111, connected: true),
      candidate("b", "f1", changedAt: 50, connected: true),
      candidate("b", "f2", changedAt: 49, connected: true),
    ]

    let picked = AskSourcePicker.pick(focused: nil, waiting: waiting, fallback: fallback, limit: 12)
    #expect(picked.count == 12)
    #expect(picked.last?.ref == "b/f1")
    #expect(!picked.contains { $0.ref == "offline/f0" })
  }

  @Test func breaksEqualTimestampTiesDeterministically() {
    let waiting = [
      candidate("b", "s2", changedAt: 500),
      candidate("a", "s2", changedAt: 500),
      candidate("a", "s1", changedAt: 500),
    ]
    let picked = AskSourcePicker.pick(focused: nil, waiting: waiting)
    #expect(picked.map(\.ref) == ["a/s1", "a/s2", "b/s2"])
  }

  @Test func returnsEmptyWhenLimitIsNonPositive() {
    let waiting = [candidate("a", "s1", changedAt: 100)]
    #expect(AskSourcePicker.pick(focused: nil, waiting: waiting, limit: 0).isEmpty)
  }
}
