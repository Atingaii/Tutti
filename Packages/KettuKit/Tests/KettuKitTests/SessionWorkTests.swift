import Foundation
import Testing

@testable import KettuKit

private func session(_ changes: [String: Any] = [:]) throws -> SessionSummary {
  var fields: [String: Any] = [
    "id": "s", "agentId": "claude-code", "projectPath": "/p", "scratch": false, "status": "ready",
    "attention": "unread", "permissionCount": 0, "createdAt": 1, "updatedAt": 2, "origin": "user", "missing": false,
    "lastTurn": ["reason": "end_turn", "endedAt": 1_000_000],
  ]
  fields.merge(changes) { _, new in new }
  return try JSONDecoder().decode(SessionSummary.self, from: JSONSerialization.data(withJSONObject: fields))
}

/// A summary's `stillRunning` as hosts send it.
private func left(
  _ commands: Int = 0, _ subagents: Int = 0, monitors: Int = 0, workflows: Int = 0, scheduled: Int = 0,
  unnamed: Bool = false
) -> [String: Any] {
  [
    "commands": commands, "subagents": subagents, "monitors": monitors, "workflows": workflows,
    "scheduled": scheduled, "unnamed": unnamed, "reportsBack": true,
  ]
}

/// A turn an agent keeps open while it waits on its tasks.
private var open: [String: Any] { ["status": "running", "phase": "waiting_background", "lastTurn": NSNull()] }

@Suite struct SessionWorkTests {
  @Test func goesByTheStatusAloneWithoutStillRunning() throws {
    #expect(try session().work == .ended)
    #expect(try session(["status": "running"]).work == .running)
    #expect(try session(["status": "awaiting_permission"]).work == .running)
    #expect(try session(open).work == .running)
  }

  @Test func countsEveryKindOfTaskButScheduledWakeUps() throws {
    #expect(try session(["stillRunning": left(1, 2, monitors: 3, workflows: 4)]).work == .background(tasks: 10))
    #expect(try session(["stillRunning": left(1, scheduled: 5)]).work == .background(tasks: 1))
    #expect(try session(["stillRunning": left(scheduled: 2)]).work == .ended)
    // An older host leaves the newer kinds out.
    #expect(try session(["stillRunning": ["commands": 0, "subagents": 1]]).work == .background(tasks: 1))
  }

  @Test func endsOnlyWithTheLastTask() throws {
    #expect(try session(["stillRunning": left(2)]).work == .background(tasks: 2))
    #expect(try session(["stillRunning": left(1)]).work == .background(tasks: 1))
    #expect(try session(["stillRunning": left()]).work == .ended)
    #expect(try session(["stillRunning": NSNull()]).work == .ended)
  }

  @Test func runsAgainWhenATaskWakesTheAgent() throws {
    #expect(
      try session(["status": "running", "phase": "thinking", "stillRunning": left(1)]).work == .running)
    #expect(try session(["status": "running", "stillRunning": left(1)]).work == .running)
    #expect(try session(["status": "awaiting_permission", "stillRunning": left(1)]).work == .running)
  }

  @Test func waitsWhileTheTurnIsHeldOpen() throws {
    let held = { (still: Any) in try session(open.merging(["stillRunning": still]) { _, new in new }).work }
    #expect(try held(left(0, 2)) == .background(tasks: 2))
    #expect(try held(left(unnamed: true)) == .background(tasks: nil))
    #expect(try held(left(scheduled: 1)) == .ended)
    // Nothing is left to wait for, but the turn has not ended.
    #expect(try held(NSNull()) == .running)
  }

  @Test func aFailureIsNotAReply() throws {
    #expect(try session(["attention": "error", "stillRunning": left(1)]).work == .ended)
    let limit = ["reason": "limit", "endedAt": 5] as [String: Any]
    #expect(try session(["lastTurn": limit, "stillRunning": left(1)]).work == .ended)
  }

  @Test func addsUpSeveralSessions() {
    #expect(SessionWork.together([]) == .ended)
    #expect(SessionWork.together([.ended, .background(tasks: 2), .background(tasks: 1)]) == .background(tasks: 3))
    #expect(SessionWork.together([.background(tasks: nil), .ended]) == .background(tasks: nil))
    #expect(SessionWork.together([.background(tasks: 2), .running]) == .running)
  }
}

@Suite struct BackgroundWaitsTests {
  private let later = Date(timeIntervalSince1970: 9_000)

  @Test func isDoneWhenItsLastTaskEnds() throws {
    var waits = BackgroundWaits()
    waits.note([try session(["stillRunning": left(1)])], host: "h")
    let done = try session(["stillRunning": NSNull()])
    waits.note([done], host: "h", now: later)
    #expect(waits.endedAt(done, host: "h") == 9_000_000)
    // Seen again it stays done from then, and another host's session of that id is its own.
    waits.note([done], host: "h", now: later.addingTimeInterval(60))
    #expect(waits.endedAt(done, host: "h") == 9_000_000)
    #expect(waits.endedAt(done, host: "other") == 1_000_000)
  }

  @Test func isDoneWithItsTurnOtherwise() throws {
    var waits = BackgroundWaits()
    let done = try session(["stillRunning": NSNull()])
    waits.note([done], host: "h", now: later)
    #expect(waits.endedAt(done, host: "h") == 1_000_000)
    // A task woke the agent, whose new turn ends by itself.
    waits.note([try session(["stillRunning": left(1)])], host: "h")
    waits.note([try session(["status": "running", "stillRunning": left()])], host: "h")
    let next = try session([
      "stillRunning": NSNull(), "lastTurn": ["reason": "end_turn", "endedAt": 2_000_000] as [String: Any],
    ])
    waits.note([next], host: "h", now: later)
    #expect(waits.endedAt(next, host: "h") == 2_000_000)
  }
}

@Suite struct BackgroundActivityTests {
  private let host = Relay.hostId(publicKey: Data("mac".utf8))

  private func shown(_ fields: [String: JSONValue]) throws -> LiveActivityShown {
    var json: [String: JSONValue] = [
      "v": 1, "host": .string(host), "hostName": "mac", "at": 1, "tag": "t", "kind": "turn-ended", "sessionId": "s",
    ]
    json.merge(fields) { _, new in new }
    return LiveActivityShown(try #require(PushContent(localJSON: .object(json))))
  }

  @Test func showsAReplyWithTasksLeftAsWaiting() throws {
    let two = try shown(["backgroundTasks": 2])
    #expect(two.kind == .background)
    #expect(two.facts.backgroundTasks == 2)
    #expect(two.hasContent)
    #expect(try shown(["waitsOnBackground": true]).kind == .background)
    #expect(try shown(["backgroundTasks": 0]).kind == .ended)
    #expect(try shown([:]).kind == .ended)
  }

  /// Reply, wake-up, reply again, last task over: each reply sounds once and nothing else does.
  @Test func soundsOncePerReply() throws {
    var gate = LiveActivitySoundGate()
    func alerts(_ next: LiveActivitySoundState?, over existing: LiveActivitySoundState? = nil) -> Bool {
      let decision = gate.evaluate(
        next: next, existingDisplayed: existing, preferences: NotificationSoundPreferences(),
        themeSounds: ThemeNotificationSoundsSnapshot(), ledger: NotificationSoundLedger(), isAppActive: false,
        isFocusedSession: false, now: Date(timeIntervalSince1970: 1_000))
      return decision != .silent
    }
    let running = LiveActivitySoundState(kind: .running, host: host, sessionId: "s")
    let waiting = try #require(
      LiveActivitySoundState(shown: shown(["backgroundTasks": 1, "dismissKey": "ended:mac:s:1"])))
    let done = try #require(LiveActivitySoundState(shown: shown(["dismissKey": "ended:mac:s:1"])))
    let next = try #require(LiveActivitySoundState(shown: shown(["dismissKey": "ended:mac:s:2"])))
    #expect(!alerts(running))
    #expect(alerts(waiting))
    #expect(!alerts(running))
    #expect(!alerts(waiting))
    #expect(!alerts(done))
    #expect(alerts(next))
    // Back in front, the card that is already up is not news when its last task ends.
    gate.resetAll()
    #expect(!alerts(done, over: waiting))
    // A turn held open has not replied yet.
    let held = try #require(LiveActivitySoundState(shown: shown(["waitsOnBackground": true])))
    #expect(!alerts(held))
    #expect(alerts(next))
  }
}
