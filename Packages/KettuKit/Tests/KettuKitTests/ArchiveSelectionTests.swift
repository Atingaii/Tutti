import Testing

@testable import KettuKit

@Suite struct ArchiveSelectionTests {
  private func session(
    _ id: String, parent: String? = nil, origin: String = "user", status: String = "ready",
    archived: Bool = false
  ) throws -> SessionSummary {
    let json: JSONValue = [
      "id": .string(id), "agentId": "codex", "projectPath": "/tmp/project", "scratch": false, "title": "Title",
      "status": .string(status), "attention": "none", "permissionCount": 0, "createdAt": 1, "updatedAt": 1,
      "parentId": parent.map { .string($0) } ?? .null, "origin": .string(origin), "description": nil,
      "missing": false, "branch": nil, "pr": nil, "model": nil, "pinnedAt": nil,
      "archivedAt": archived ? 2 : nil,
    ]
    return try json.decode()
  }

  private func byId(_ sessions: [SessionSummary]) -> [String: SessionSummary] {
    Dictionary(uniqueKeysWithValues: sessions.map { ($0.id, $0) })
  }

  @Test func findsWhatRunsAmongThePickedAndUnderThem() throws {
    let summaries = try byId([
      session("busy", status: "running"),
      session("parent"),
      session("helper", parent: "parent", origin: "subagent", status: "running"),
      session("grandchild", parent: "helper", status: "running"),
      session("gone", parent: "parent", status: "running", archived: true),
      session("idle"),
    ])
    let selection = ArchiveSelection(["busy", "parent", "idle"], summaries: summaries)
    #expect(selection.running.map(\.id) == ["busy", "grandchild"])
    #expect(selection.hasUnpickedSubSessions)
    let idle = ArchiveSelection(["idle"], summaries: summaries)
    #expect(idle.running.isEmpty)
    #expect(!idle.hasUnpickedSubSessions)
  }

  @Test func takesAPickedSessionUnderAnotherOnce() throws {
    let summaries = try byId([
      session("parent"), session("child", parent: "parent", status: "running"),
    ])
    let selection = ArchiveSelection(["parent", "child"], summaries: summaries)
    #expect(selection.running.map(\.id) == ["child"])
    #expect(!selection.hasUnpickedSubSessions)
    #expect(selection.targets(subSessions: true) == ["parent"])
    #expect(selection.targets(subSessions: false) == ["child", "parent"])
  }
}
