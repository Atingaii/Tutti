import Testing

@testable import KettuKit

struct ArchiveStakeTests {
  private func summary(_ id: String, _ status: String) throws -> SessionSummary {
    let json: JSONValue = [
      "id": .string(id), "agentId": "codex", "projectPath": "/tmp/project", "scratch": false, "title": "Title",
      "status": .string(status), "attention": "none", "permissionCount": 0, "createdAt": 1, "updatedAt": 2,
      "parentId": nil, "origin": "user", "description": nil, "missing": false, "branch": nil, "pr": nil, "model": nil,
      "pinnedAt": nil, "archivedAt": nil, "task": nil,
    ]
    return try json.decode()
  }

  @Test func asksForASessionThatRunsWithNothingUnderIt() throws {
    for status in ["starting", "running", "awaiting_permission"] {
      let stake = ArchiveStake(try summary("a", status), subSessions: [])
      #expect(stake.asks, "\(status)")
      #expect(stake.own && !stake.subSessions)
    }
  }

  @Test func asksForASubSessionThatRuns() throws {
    let stake = ArchiveStake(try summary("a", "ready"), subSessions: [try summary("b", "running")])
    #expect(stake.asks)
    #expect(!stake.own && stake.subSessions)
  }

  @Test func doesNotAskWhenNothingRuns() throws {
    let stake = ArchiveStake(try summary("a", "ready"), subSessions: [try summary("b", "ready")])
    #expect(!stake.asks)
  }
}
