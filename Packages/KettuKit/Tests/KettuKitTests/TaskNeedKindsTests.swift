import Foundation
import Testing

@testable import KettuKit

struct TaskNeedKindsTests {
  private let project = "/Users/me/habit-tracker"

  private func session(_ id: String, waiting: Bool, parentId: String? = nil, origin: String = "task") throws
    -> SessionSummary
  {
    try JSONValue.object([
      "id": .string(id), "agentId": "claude-code", "projectPath": .string(project), "scratch": false,
      "title": .string(id), "status": .string(waiting ? "awaiting_permission" : "running"),
      "attention": .string(waiting ? "permission" : "none"), "permissionCount": .int(waiting ? 1 : 0),
      "createdAt": 1_000, "updatedAt": 2_000, "parentId": parentId.map(JSONValue.string) ?? nil,
      "origin": .string(origin), "description": nil, "missing": false,
    ]).decode()
  }

  private func task(
    needsYou: Bool = true,
    needKinds: [String]? = nil,
    includeNeedKinds: Bool = true,
    steps: [JSONValue]
  ) throws -> TaskSummary {
    var obj: JSONObject = [
      "id": "t-1", "projectPath": .string(project), "title": "Export shortcut",
      "workflowId": "feature-development", "workflowName": "Feature development", "status": "running",
      "end": nil, "steps": .array(steps), "at": 2, "needsYou": .bool(needsYou), "error": false, "running": false,
      "branch": "kettu/export-shortcut", "worktreePath": nil, "agents": ["claude-code"], "pinnedAt": nil,
      "archivedAt": nil, "unread": false, "createdAt": 1_000, "updatedAt": 2_000,
    ]
    if includeNeedKinds, let needKinds {
      obj["needKinds"] = .array(needKinds.map(JSONValue.string))
    }
    return try JSONValue.object(obj).decode()
  }

  private func step(_ id: String, state: String = "needs_you", sessionId: String? = "s-build") -> JSONValue {
    [
      "id": .string(id), "name": .string(id.capitalized), "state": .string(state), "rounds": 1,
      "agentId": "claude-code", "sessionId": sessionId.map(JSONValue.string) ?? nil,
      "startedAt": 1_000, "endedAt": nil,
    ]
  }

  private func buildNode(task: TaskSummary, summaries: [String: SessionSummary]) -> HomeTreeNode {
    let built = HomeTreeBuilder.build(summaries: summaries, tasks: [task.id: task], projects: [])
    return built.nodes.first { $0.id == task.id }!
  }

  @Test func askingOnlyWithWaitingStepSessionDelegatesToSession() throws {
    let stepSession = try session("s-build", waiting: true)
    let t = try task(needKinds: ["asking"], steps: [step("build")])
    let node = buildNode(task: t, summaries: [stepSession.id: stepSession])
    #expect(!node.ownWaits)
    #expect(node.needsYou)
    #expect(node.requests == 1)
  }

  @Test func askingAndReviewKeepsTaskOwnNeed() throws {
    let stepSession = try session("s-build", waiting: true)
    let reviewSession = try session("s-design", waiting: false)
    let t = try task(
      needKinds: ["asking", "review"],
      steps: [step("design", sessionId: "s-design"), step("build", sessionId: "s-build")]
    )
    let node = buildNode(task: t, summaries: [stepSession.id: stepSession, reviewSession.id: reviewSession])
    #expect(node.ownWaits)
    #expect(node.needsYou)
    #expect(node.requests == 2)
  }

  @Test func questionKeepsTaskOwnNeed() throws {
    let stepSession = try session("s-build", waiting: false)
    let t = try task(needKinds: ["question"], steps: [step("build")])
    let node = buildNode(task: t, summaries: [stepSession.id: stepSession])
    #expect(node.ownWaits)
    #expect(node.needsYou)
    #expect(node.requests == 1)
  }

  @Test func legacyHostWithWaitingStepSessionDelegatesToSession() throws {
    let stepSession = try session("s-build", waiting: true)
    let t = try task(includeNeedKinds: false, steps: [step("build")])
    let node = buildNode(task: t, summaries: [stepSession.id: stepSession])
    #expect(t.needKinds == nil)
    #expect(!node.ownWaits)
    #expect(node.needsYou)
    #expect(node.requests == 1)
  }

  @Test func legacyHostWithoutWaitingStepSessionKeepsTaskOwnNeed() throws {
    let stepSession = try session("s-build", waiting: false)
    let t = try task(includeNeedKinds: false, steps: [step("build")])
    let node = buildNode(task: t, summaries: [stepSession.id: stepSession])
    #expect(t.needKinds == nil)
    #expect(node.ownWaits)
    #expect(node.needsYou)
    #expect(node.requests == 1)
  }

  @Test func unknownNeedKindKeepsTaskOwnNeed() throws {
    let stepSession = try session("s-build", waiting: false)
    let t = try task(needKinds: ["future_kind"], steps: [step("build")])
    let node = buildNode(task: t, summaries: [stepSession.id: stepSession])
    #expect(t.needKinds == ["future_kind"])
    #expect(node.ownWaits)
    #expect(node.needsYou)
    #expect(node.requests == 1)
  }

  @Test func askingOnlyWithUnloadedStepSessionStaysVisible() throws {
    let t = try task(needKinds: ["asking"], steps: [step("build")])
    let node = buildNode(task: t, summaries: [:])
    #expect(node.ownWaits)
    #expect(node.needsYou)
    #expect(node.requests == 1)
  }

  @Test func askingOnlyWithWaitingSubagentCountsOnce() throws {
    let stepSession = try session("s-build", waiting: false)
    let subagent = try session("s-sub", waiting: true, parentId: "s-build", origin: "subagent")
    let t = try task(needKinds: ["asking"], steps: [step("build")])
    let node = buildNode(task: t, summaries: [stepSession.id: stepSession, subagent.id: subagent])
    #expect(!node.ownWaits)
    #expect(node.needsYou)
    #expect(node.requests == 1)
  }

  @Test func askingOnlyWithLoadedIdleStepSessionClearsStaleTask() throws {
    let stepSession = try session("s-build", waiting: false)
    let t = try task(needKinds: ["asking"], steps: [step("build")])
    let node = buildNode(task: t, summaries: [stepSession.id: stepSession])
    #expect(!node.ownWaits)
    #expect(!node.needsYou)
    #expect(node.requests == 0)
  }
}
