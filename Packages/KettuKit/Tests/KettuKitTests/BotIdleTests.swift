import Foundation
import Testing

@testable import KettuKit

/// Which Bots the cleanup may offer to delete.
struct BotIdleTests {
  private let now = 100 * 24 * 60 * 60 * 1000.0

  private func bot(_ id: String) -> BotView {
    BotView(id: id, name: id, handle: id, createdAt: 1)
  }

  private func routine(for botId: String, enabled: Bool) throws -> Routine {
    let object: JSONValue = [
      "id": .string("r-\(botId)"), "name": "Report", "prompt": "p", "agentId": "claude-code", "projectPath": .null,
      "botId": .string(botId), "options": [],
      "trigger": ["kind": "schedule", "schedule": ["kind": "once", "at": "2026-01-01T09:00"]],
      "scope": ["level": "read", "web": false], "timeLimitMinutes": 60, "enabled": .bool(enabled), "createdAt": 0,
      "updatedAt": 0, "checkedThrough": 0, "state": .string(enabled ? "on" : "off"), "nextRunAt": .null,
      "pause": .null, "activeRun": .null, "lastRun": .null, "unseen": ["failed": 0, "ended": 0], "sessions": 0,
    ]
    return try object.decode(as: Routine.self)
  }

  @Test func botWithARoutineIsKeptEvenWhileTheRoutineIsOff() throws {
    let idle = BotView.idle(
      [bot("on"), bot("off"), bot("none")],
      routines: [try routine(for: "on", enabled: true), try routine(for: "off", enabled: false)], channels: [], now: now
    )
    #expect(idle.map(\.id) == ["none"])
  }

  @Test func nothingIsOfferedWhileRoutinesAreNotRead() {
    #expect(BotView.idle([bot("none")], routines: nil, channels: [], now: now).isEmpty)
  }
}
