import Foundation
import Testing

@testable import KettuKit

// Sub-agents as the host writes them: what each runs on, and how many of a session's run now.

struct SubagentModels {
  private func ran(_ fields: JSONObject) throws -> SubagentModel {
    let base: JSONObject = ["description": nil, "canCancel": true, "stateKnown": true]
    return SubagentModel(try JSONValue.object(base.merging(fields) { $1 }).decode())
  }

  private func config() throws -> [ConfigOption] {
    try JSONValue.array([
      [
        "id": "model", "name": "Model", "category": "model", "type": "select", "value": "opus",
        "choices": [
          ["value": "default", "name": "Default", "modelId": "claude-opus-5-6[1m]", "shownAs": "opus"],
          ["value": "opus", "name": "Opus 5.6"],
          ["value": "haiku", "name": "Haiku 5.5", "modelId": "claude-haiku-5-5"],
        ],
      ],
      [
        "id": "effort", "name": "Effort", "category": "thought_level", "type": "select", "value": "high",
        "choices": [["value": "high", "name": "High"], ["value": "max", "name": "Maximum"]],
      ],
    ]).decode()
  }

  @Test func readsWhatTheHostTells() throws {
    #expect(try ran(["model": "claude-haiku-5-5", "effort": "high"]).effort == "high")
    // Hosts before the effort, and much older ones before the model.
    #expect(try ran(["model": "claude-haiku-5-5"]).effort == nil)
    #expect(try ran([:]).model == nil)
    #expect(try ran(["model": " ", "effort": ""]) == SubagentModel(nil))
  }

  @Test func splitsAnEffortBehindTheModel() throws {
    let split = try ran(["model": "openai/gpt-5.5 (medium)"])
    #expect(split.model == "openai/gpt-5.5")
    #expect(split.effort == "medium")
    // A model's own name can end in parentheses, and an effort told apart is not looked for.
    #expect(try ran(["model": "local/qwen (preview)"]).model == "local/qwen (preview)")
    #expect(try ran(["model": "my model (high)"]).effort == nil)
    #expect(try ran(["model": "a/b (high)", "effort": "low"]).model == "a/b (high)")
  }

  @Test func namesTheModelAsTheMenuDoes() throws {
    let config = try config()
    #expect(try ran(["model": "claude-haiku-5-5-20261001"]).choice(in: config)?.name == "Haiku 5.5")
    #expect(try ran(["model": "claude-opus-5-6"]).choice(in: config)?.name == "Opus 5.6")
    #expect(try ran(["model": "other/model"]).choice(in: config) == nil)
    #expect(try ran([:]).choice(in: config) == nil)
  }

  @Test func namesTheEffortAsTheMenuDoes() throws {
    let config = try config()
    #expect(try ran(["model": "claude-haiku-5-5", "effort": "max"]).effortName(in: config) == "Maximum")
    #expect(try ran(["model": "claude-haiku-5-5", "effort": "xhigh"]).effortName(in: config) == "Xhigh")
    #expect(try ran(["model": "claude-haiku-5-5"]).effortName(in: config) == nil)
    #expect(try ran(["effort": "high"]).effortName(in: config) == nil)
  }

  @Test func readsASwarmMembersEffortAtTheEndOfItsModel() throws {
    let config = try config()
    let served: Set = ["opencode/deepseek-v4.1-flash", "vendor/model-high"]
    func ran(_ id: String?) -> SubagentModel { SubagentModel(swarm: id, in: config) { served.contains($0) } }

    #expect(ran("claude-haiku-5-5-max").choice(in: config)?.name == "Haiku 5.5")
    #expect(ran("claude-haiku-5-5-max").effortName(in: config) == "Maximum")
    #expect(ran("opencode/deepseek-v4.1-flash-high").model == "opencode/deepseek-v4.1-flash")
    #expect(ran("opencode/deepseek-v4.1-flash-high").effort == "high")
    // A model's own name can end so, and an unknown one keeps its whole id.
    #expect(ran("vendor/model-high").model == "vendor/model-high")
    #expect(ran("vendor/model-high").effort == nil)
    #expect(ran("other/model-high").model == "other/model-high")
    #expect(ran("other/model-high").effort == nil)
    #expect(ran(" ").model == nil)

    let member: JSONObject = ["model": "old", "swarmMember": ["name": "w", "model": "claude-haiku-5-5-high"]]
    let base: JSONObject = ["description": nil, "canCancel": true, "stateKnown": true]
    let info: SubagentInfo = try JSONValue.object(base.merging(member) { $1 }).decode()
    #expect(SubagentModel(info, in: config).model == "claude-haiku-5-5")
    #expect(SubagentModel(info, in: config).effort == "high")
  }
}

struct SubagentCounts {
  private func session(
    _ id: String, parent: String? = nil, origin: String = "subagent", status: String = "running",
    archived: Bool = false, stillRunning: Int? = nil
  ) throws -> SessionSummary {
    var fields: JSONObject = [
      "id": .string(id), "agentId": "claude-code", "projectPath": "/tmp/app", "scratch": false, "title": .string(id),
      "status": .string(status), "attention": "none", "permissionCount": 0, "createdAt": 1, "updatedAt": 1,
      "parentId": parent.map(JSONValue.string) ?? .null, "origin": .string(origin), "description": nil,
      "missing": false, "archivedAt": archived ? 1 : nil,
    ]
    if let stillRunning { fields["stillRunning"] = ["subagents": .int(stillRunning)] }
    return try JSONValue.object(fields).decode()
  }

  private func summaries() throws -> [String: SessionSummary] {
    let all = [
      try session("main", origin: "user", status: "ready"),
      try session("a", parent: "main", status: "closed"),
      try session("a1", parent: "a"),
      try session("a2", parent: "a1", status: "starting"),
      try session("b", parent: "main", status: "awaiting_permission"),
      try session("gone", parent: "main", archived: true),
      // A session of its own under it has its own sub-agents.
      try session("child", parent: "main", origin: "user"),
      try session("c", parent: "child"),
    ]
    return Dictionary(uniqueKeysWithValues: all.map { ($0.id, $0) })
  }

  @Test func countsWhatRunsAtAnyDepth() throws {
    let summaries = try summaries()
    let all = SessionSubagents.allSubagents(of: "main", in: summaries)
    #expect(all.map(\.id) == ["a", "a1", "a2", "b"])
    #expect(SessionSubagents.runningCount(all, of: summaries["main"]) == 3)
    #expect(SessionSubagents.TreeIndex(summaries: summaries).allSubagents(of: "main") == all)
  }

  @Test func takesTheHostsCountWhenItIsAhead() throws {
    let ahead = try session("main", origin: "user", stillRunning: 2)
    #expect(SessionSubagents.runningCount([], of: ahead) == 2)
    #expect(SessionSubagents.runningCount(try [session("a"), session("b"), session("c")], of: ahead) == 3)
  }

  @Test func homeCountsTheSameAndFollowsANestedOne() throws {
    var summaries = try summaries()
    let (nodes, index) = HomeTreeBuilder.build(summaries: summaries, tasks: [:], projects: [])
    let main = try #require(nodes.first { $0.id == "main" })
    #expect(main.allSubagents == SessionSubagents.allSubagents(of: "main", in: summaries))
    #expect(main.subagents.map(\.id) == ["a", "b"])
    #expect(index.parents["a2"] == "main")

    summaries["a2"] = try session("a2", parent: "a1", status: "closed")
    let rebuilt = try #require(HomeTreeBuilder.rebuild(main, summaries: summaries, tasks: [:], index: index))
    #expect(SessionSubagents.runningCount(rebuilt.allSubagents, of: rebuilt.session) == 2)
  }
}
