import Foundation
import Testing

@testable import KettuKit

// The host's clock against this device's, from the `hostNow` of a snapshot (`src/shared/thread.ts`),
// with the desktop's threshold (`src/renderer/src/stores/threads.ts`).

private let session: JSONObject = [
  "id": "s1", "agentId": "claude-code", "projectPath": "/p", "acpSessionId": "acp-1", "status": "running",
  "title": nil, "config": [], "commands": [], "usage": nil, "error": nil, "turnStartedAt": 1_000,
  "turnStartUsed": nil, "createdAt": 1, "updatedAt": 1, "parentId": nil, "origin": "user", "subagent": nil,
  "routine": nil, "queue": [], "queuePaused": false,
]

/// A snapshot whose host's clock is `ahead` milliseconds before this device's; nil says no time.
private func snapshot(ahead: Double?) -> JSONValue {
  var json: JSONObject = ["session": .object(session), "entries": [], "seq": 1, "older": nil, "plan": nil]
  if let ahead { json["hostNow"] = .double(Date.now.timeIntervalSince1970 * 1000 + ahead) }
  return .object(json)
}

private let now = Date(timeIntervalSince1970: 1_800_000_000)
private let nowMs = 1_800_000_000_000.0

@MainActor
@Suite struct HostClockReadings {
  @Test func readsAStartOnThisDevicesClock() {
    let clock = HostClock()
    // Five minutes ahead: a turn that began 40 seconds ago would show nothing for minutes.
    clock.read(hostNow: nowMs + 300_000, at: now)
    #expect(clock.offset == -300_000)
    #expect(clock.local(nowMs + 260_000) == nowMs - 40_000)
    #expect(clock.hostTime(now).timeIntervalSince1970 * 1000 == nowMs + 300_000)

    let behind = HostClock()
    behind.read(hostNow: nowMs - 300_000, at: now)
    #expect(behind.local(nowMs - 340_000) == nowMs - 40_000)
  }

  @Test func leavesTimesAloneWithoutTheHostsTime() {
    let clock = HostClock()
    clock.read(hostNow: nil, at: now)
    #expect(clock.measured == nil)
    #expect(!clock.isFresh)
    #expect(clock.local(nowMs) == nowMs)
    #expect(clock.hostTime(now) == now)
  }

  @Test func takesASmallDifferenceForTheWayHere() {
    let clock = HostClock()
    clock.read(hostNow: nowMs - 1_999, at: now)
    #expect(clock.measured == 0)
    clock.read(hostNow: nowMs - 2_000, at: now)
    #expect(clock.measured == 2_000)
  }

  @Test func holdsStillBetweenCloseReadings() {
    let clock = HostClock()
    clock.read(hostNow: nowMs - 60_000, at: now)
    clock.read(hostNow: nowMs - 60_700, at: now)
    #expect(clock.offset == 60_000)
    clock.read(hostNow: nowMs - 63_000, at: now)
    #expect(clock.offset == 63_000)
  }

  @Test func readsAgainAfterAReconnect() {
    let clock = HostClock()
    clock.read(hostNow: nowMs - 60_000, at: now)
    #expect(clock.isFresh)
    clock.reconnected()
    #expect(!clock.isFresh)
    // What was known holds meanwhile, a session that is not live says nothing, and then the host's
    // clock is right.
    clock.read(hostNow: nil, at: now)
    #expect(clock.offset == 60_000)
    clock.read(hostNow: nowMs - 100, at: now)
    #expect(clock.measured == 0)
  }
}

/// This device five minutes ahead of the host, five behind, and right.
private let differences = [300_000.0, -300_000, 0]

/// What says how long ago a time of the host's was.
@MainActor
@Suite struct HostClockAges {
  @Test(arguments: differences) func countsFromTheHostsOwnClock(ahead: Double) {
    let clock = HostClock()
    clock.read(hostNow: nowMs - ahead, at: now)
    let stamped = nowMs - ahead - 20_000
    #expect(nowMs - clock.local(stamped) == 20_000)
  }
}

/// What counts down to a time the host set.
@MainActor
@Suite struct HostCountdowns {
  /// The clock of a host this device is `ahead` milliseconds before.
  private func hostClock(ahead: Double) -> HostClock {
    let clock = HostClock()
    clock.read(hostNow: nowMs - ahead, at: now)
    return clock
  }

  private func request(ahead: Double, remainingMs: JSONValue?) throws -> DiscoveryConfirm {
    let hostNow = nowMs - ahead
    var asked: JSONObject = [
      "state": "confirm",
      "device": [
        "name": "Sam's iPad", "model": "iPad Pro", "kind": "ios", "platform": "iPadOS 26.1", "known": false,
      ],
      "code": "482915", "startedAt": .double(hostNow), "expiresAt": .double(hostNow + 300_000),
      "deviceConfirmed": false,
    ]
    if let remainingMs { asked["remainingMs"] = remainingMs }
    let event = try #require(DiscoveryRequest(json: ["requestId": 1, "request": .object(asked)]))
    return try #require(event.confirm)
  }

  @Test(arguments: differences) func aRequestInASessionHasTheTimeTheHostGaveIt(ahead: Double) {
    let clock = hostClock(ahead: ahead)
    let expiresAt = nowMs - ahead + 120_000
    #expect(clock.secondsLeft(until: expiresAt, at: now) == 120)
    #expect(clock.secondsLeft(until: expiresAt, at: now.addingTimeInterval(119)) == 1)
    #expect(clock.secondsLeft(until: expiresAt, at: now.addingTimeInterval(121)) == 0)
    #expect(clock.hostMs(now) == nowMs - ahead)
  }

  @Test(arguments: differences) func aDeviceToConfirmEndsWhenTheHostEndsIt(ahead: Double) throws {
    // Just asked, then heard again with a minute left.
    #expect(try request(ahead: ahead, remainingMs: 300_000).endsAt(arrived: now) == nowMs + 300_000)
    #expect(try request(ahead: ahead, remainingMs: 60_000).endsAt(arrived: now) == nowMs + 60_000)
    #expect(try request(ahead: ahead, remainingMs: 0).endsAt(arrived: now) == nowMs)
    // Never longer than a request lasts.
    #expect(try request(ahead: ahead, remainingMs: 900_000).endsAt(arrived: now) == nowMs + 300_000)
  }

  @Test(arguments: differences) func anOlderHostsRequestEndsByTheHostsTime(ahead: Double) throws {
    let unsaid: [JSONValue?] = [nil, .null, "300000", -1]
    for remainingMs in unsaid {
      let confirm = try request(ahead: ahead, remainingMs: remainingMs)
      #expect(confirm.remainingMs == nil)
      #expect(confirm.endsAt(arrived: now) == nowMs - ahead + 300_000)
    }
  }
}

@MainActor
@Suite struct HostClockRequests {
  private func near(_ clock: HostClock, _ offset: Double) -> Bool { abs(clock.offset - offset) < 1_500 }

  @Test func everySnapshotAHostSendsSetsItsClock() async throws {
    let channel = CallRecorder([
      "sessions.open": snapshot(ahead: 600_000), "sessions.snapshot": snapshot(ahead: -600_000),
    ])
    let opened = HostClient(channel: channel)
    _ = try await opened.open("s1")
    #expect(near(opened.clock, -600_000))

    let watched = HostClient(channel: channel)
    _ = try await watched.watchAndOpen("s1")
    #expect(near(watched.clock, -600_000))

    let read = HostClient(channel: channel)
    _ = try await read.snapshot("s1")
    #expect(near(read.clock, 600_000))
    // Each host has its own.
    #expect(near(opened.clock, -600_000))
  }

  @Test func theScreensReadAgainAfterAReconnectSetIt() async {
    let client = HostClient(channel: CallRecorder(["sessions.open": snapshot(ahead: 600_000)]))
    let screens = SessionScreens(client: client)
    screens.appear(UUID(), sessionId: "s1")
    _ = await screens.reconnected()
    #expect(near(client.clock, -600_000))
  }

  @Test func asksForTheClockWithoutEntries() async throws {
    let channel = CallRecorder(["sessions.snapshot": snapshot(ahead: 600_000)])
    let client = HostClient(channel: channel)
    try await client.readClock("s1")
    #expect(near(client.clock, -600_000))
    let asked = try #require(channel.last)
    #expect(asked.method == "sessions.snapshot")
    #expect(asked.params["sessionId"] == "s1")
    #expect(asked.params["from"] == .int(Int(Int32.max)))
  }

  @Test func anOlderHostChangesNothing() async throws {
    let client = HostClient(channel: CallRecorder(["sessions.open": snapshot(ahead: nil)]))
    #expect(try await client.open("s1").hostNow == nil)
    #expect(client.clock.measured == nil)
  }
}

@Suite struct PushHostClocks {
  private let key = Data(repeating: 1, count: 32)

  @Test func movesASealedStartToThisDevicesClock() {
    let host = PushHosts.Host(id: "h", key: key, appId: "a", name: "Studio", clockOffset: -300_000)
    #expect(host.local(now) == now.addingTimeInterval(-300))
    #expect(PushHosts.Host(id: "h", key: key, appId: "a", name: "Studio").local(now) == now)
  }

  @Test func readsAFileFromBeforeTheClock() throws {
    let file = #"{"hosts":[{"id":"h","key":"\#(key.base64EncodedString())","appId":"a","name":"Studio"}]}"#
    #expect(try JSONDecoder().decode(PushHosts.self, from: Data(file.utf8)).host("h")?.clockOffset == nil)
  }

  @Test func keepsEachHostsOwnOffset() {
    let known = ["Studio", "Laptop"].enumerated().map { index, name in
      KnownHost(name: name, publicKey: Data(repeating: UInt8(index + 1), count: 32), addresses: [], platform: "darwin")
    }
    let keys = [known[0].id: key, known[1].id: Data(repeating: 9, count: 32)]
    let earlier = PushHosts(known: known, liveKeys: keys, clockOffsets: [known[0].id: 60_000, known[1].id: 90_000])
    // After a launch only one of them said its time again.
    let next = PushHosts(known: known, liveKeys: keys, clockOffsets: [known[0].id: 0]).keepingClockOffsets(of: earlier)
    #expect(next.hosts.map(\.clockOffset) == [0, 90_000])
    #expect(
      PushHosts(known: known, liveKeys: keys).keepingClockOffsets(of: nil).hosts.map(\.clockOffset) == [nil, nil])
  }
}
