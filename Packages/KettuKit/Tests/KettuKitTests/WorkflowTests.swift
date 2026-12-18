import Foundation
import Synchronization
import Testing

@testable import KettuKit

// Workflow tasks and the workflow library as the agent host sends them (`src/shared/workflow.ts`)
// and validates their requests (`src/agent-host/validate.ts`).

private final class RecordingChannel: HostChannel {
  private let results: [String: JSONValue]
  private let asked = Mutex<[(String, JSONValue)]>([])

  init(_ results: [String: JSONValue] = [:]) {
    self.results = results
  }

  var requests: [(method: String, params: JSONValue)] { asked.withLock { $0.map { ($0.0, $0.1) } } }

  func request(_ method: String, _ params: JSONValue) async throws -> JSONValue {
    asked.withLock { $0.append((method, params)) }
    return results[method] ?? .null
  }

  func messages() -> AsyncStream<ChannelMessage> { AsyncStream { $0.finish() } }
}

private let workflow: JSONValue = [
  "format": 1, "name": "Feature development", "description": "Plan, build, review and ship.",
  "locales": ["zh-CN": ["name": "功能开发", "steps": ["plan": "计划"]]], "sendBackLimit": 3,
  "steps": [
    [
      "id": "plan", "name": "Plan", "prompt": "Write the plan.", "by": "agent", "handIn": "document",
      "outcomes": [["name": "Planned", "to": ["build"], "end": nil, "limit": nil]], "youReview": true,
      "hint": nil, "reviewOf": [], "tools": ["mcp": [], "skills": []],
    ],
    [
      "id": "build", "name": "Build", "prompt": "Build it.", "by": "agent", "handIn": "note",
      "outcomes": [["name": "Built", "to": ["review"], "end": nil, "limit": nil]], "youReview": false,
      "hint": "A strong coder", "reviewOf": [], "tools": ["mcp": ["github"], "skills": []],
    ],
    [
      "id": "review", "name": "Code review", "prompt": "Review it.", "by": "agent", "handIn": "outcome",
      "outcomes": [
        ["name": "Approved", "to": [], "end": "done", "limit": nil],
        ["name": "Changes needed", "to": ["build"], "end": nil, "limit": 2],
      ],
      "youReview": false, "hint": nil, "reviewOf": ["build"], "tools": ["mcp": [], "skills": []],
    ],
  ],
]

private func summaryFields(status: String = "running") -> JSONObject {
  [
    "id": "t-0123456789ab", "projectPath": "/Users/me/habit-tracker", "title": "Export shortcut",
    "workflowId": "feature-development", "workflowName": "Feature development", "status": .string(status),
    "end": nil,
    "steps": [
      [
        "id": "plan", "name": "Plan", "state": "done", "rounds": 1, "agentId": "claude-code", "sessionId": "s-plan",
        "startedAt": 1_000, "endedAt": 2_000,
      ],
      [
        "id": "build", "name": "Build", "state": "running", "rounds": 2, "agentId": "codex", "sessionId": "s-build",
        "startedAt": 3_000, "endedAt": nil,
      ],
      [
        "id": "review", "name": "Code review", "state": "not_reached", "rounds": 0, "agentId": nil, "sessionId": nil,
        "startedAt": nil, "endedAt": nil,
      ],
    ],
    "at": 2, "needsYou": true, "error": false, "running": true, "branch": "kettu/export-shortcut",
    "worktreePath": "/Users/me/.kettu/worktrees/export-shortcut", "agents": ["claude-code", "codex"],
    "pinnedAt": nil, "archivedAt": nil, "unread": false, "createdAt": 500, "updatedAt": 3_000,
  ]
}

private func taskView() -> JSONValue {
  var view = summaryFields()
  view["text"] = "Add an export shortcut to the habit list."
  view["pace"] = "balanced"
  view["paceReason"] = "A small change"
  view["workflow"] = workflow
  view["workflowHash"] = "abc123"
  view["pins"] = ["review": ["agentId": "codex", "model": nil, "effort": "high"]]
  view["notes"] = [["at": 2_500, "text": "Keep the old shortcut working."]]
  view["rounds"] = [
    [
      "id": "r1", "stepId": "plan", "n": 1, "state": "done",
      "by": ["agentId": "claude-code", "model": "opus", "effort": nil], "pickedBy": ["kind": "first"],
      "reason": nil, "sessionId": "s-plan", "branch": "kettu/export-shortcut", "queuedAt": 900,
      "startedAt": 1_000, "endedAt": 2_000, "outcome": "Planned", "note": "Two screens change.",
      "document": ["artifactId": "art_1", "version": 2, "title": "Export plan"], "sentBack": nil, "stuck": nil,
      "asking": false, "merge": nil,
    ],
    [
      "id": "r2", "stepId": "build", "n": 2, "state": "working",
      "by": ["agentId": "codex", "model": "gpt-5.5", "effort": "medium"],
      "pickedBy": ["kind": "agent", "stepId": "plan", "roundId": "r1", "agentId": "claude-code"],
      "reason": "Codex is free", "sessionId": "s-build", "branch": "kettu/export-shortcut", "queuedAt": 2_900,
      "startedAt": 3_000, "endedAt": nil, "outcome": nil, "note": nil, "document": nil,
      "sentBack": [
        "stepId": "review", "roundId": "r0", "outcome": "Changes needed", "note": "Handle empty lists.",
        "comments": [], "by": "agent", "count": 1, "limit": 2,
      ],
      "stuck": nil, "asking": true, "merge": nil,
    ],
  ]
  view["waiting"] = [
    [
      "stepId": "review", "since": 3_000, "blocked": ["kind": "limit", "agentId": "codex", "resetsAt": 9_000],
      "pick": nil,
    ]
  ]
  view["arrows"] = [["from": "plan", "outcome": "Planned", "to": ["build"], "back": false, "taken": 1, "limit": nil]]
  view["needs"] = [
    ["kind": "asking", "stepId": "build", "roundId": "r2", "sessionId": "s-build"],
    ["kind": "something_new", "stepId": "build"],
  ]
  view["from"] = ["sessionId": "s-parent"]
  return .object(view)
}

private func session(origin: String, task: JSONValue? = nil) -> JSONValue {
  var json: JSONObject = [
    "id": "s-build", "agentId": "codex", "projectPath": "/Users/me/habit-tracker", "scratch": false, "title": "Build",
    "status": "running", "attention": "none", "permissionCount": 0, "createdAt": 1, "updatedAt": 2, "parentId": nil,
    "origin": .string(origin), "description": nil, "missing": false, "branch": nil, "pr": nil, "model": nil,
    "pinnedAt": nil, "archivedAt": nil,
  ]
  if let task { json["task"] = task }
  return .object(json)
}

@Suite struct WorkflowDecoding {
  @Test func readsATaskWithItsRoundsWaitingStepsAndNeeds() throws {
    let task: TaskView = try taskView().decode()
    #expect(task.id == "t-0123456789ab" && task.title == "Export shortcut" && task.at == 2)
    #expect(task.steps.map(\.state) == [.done, .running, .notReached])
    #expect(task.workflow.stepName("plan", locale: "zh-CN") == "计划" && task.workflow.stepName("build") == "Build")
    #expect(task.pins["review"] == StepPick(agentId: "codex", model: nil, effort: "high"))
    #expect(task.rounds[1].pickedBy == .agent(stepId: "plan", roundId: "r1", agentId: "claude-code"))
    #expect(task.rounds[1].sentBack?.count == 1 && task.rounds[0].document?.version == 2)
    #expect(task.waiting[0].blocked == .limit(agentId: "codex", resetsAt: 9_000))
    // A need a newer host adds reads as unknown instead of failing the task.
    #expect(task.needs == [.asking(stepId: "build", roundId: "r2", sessionId: "s-build"), .unknown])
    #expect(task.from?.sessionId == "s-parent")
  }

  @Test func tellsArrowsBackFromArrowsForward() throws {
    let flow: Workflow = try workflow.decode()
    let review = try #require(flow.steps.last)
    #expect(!flow.isBack(from: "review", review.outcomes[0]))
    #expect(flow.isBack(from: "review", review.outcomes[1]))
    #expect(!flow.isBack(from: "plan", flow.steps[0].outcomes[0]))
  }

  @Test func keepsStatesItDoesNotKnow() throws {
    var fields = summaryFields(status: "paused")
    fields["steps"] = [
      [
        "id": "plan", "name": "Plan", "state": "sleeping", "rounds": 0, "agentId": nil, "sessionId": nil,
        "startedAt": nil, "endedAt": nil,
      ]
    ]
    let task: TaskSummary = try JSONValue.object(fields).decode()
    #expect(task.status == .unknown && task.steps[0].state == .unknown)
  }

  @Test func readsAStepSessionAndAnOriginItDoesNotKnow() throws {
    let step: SessionSummary = try session(
      origin: "task", task: ["taskId": "t-0123456789ab", "stepId": "build", "roundId": "r2"]
    ).decode()
    #expect(step.origin == .task && step.task?.stepId == "build")
    let newer: SessionSummary = try session(origin: "something_new").decode()
    #expect(newer.origin == .unknown && newer.task == nil)
  }

  @Test func readsTheLibraryAndItsApprovals() throws {
    let entry: WorkflowEntry = try JSONValue.object([
      "id": "bug-triage", "source": "agent", "workflow": workflow, "name": "Bug triage", "problems": [],
      "approval": "pending", "hash": "def456",
      "origin": ["kind": "agent", "sessionId": "s-1", "agentId": "claude-code"],
      "file": "/Users/me/.kettu/workflows/bug-triage.yaml", "addedAt": 10, "pins": [:],
    ]).decode()
    #expect(entry.source == .agent && entry.approval == .pending && !entry.usable)
    #expect(entry.origin == .agent(sessionId: "s-1", agentId: "claude-code"))
    #expect(entry.approvedAt == nil && entry.changedAt == nil)
  }

  @Test func readsChangedWorkflowApprovalSnapshotAndTimestamps() throws {
    let entryJson: JSONValue = [
      "id": "release", "source": "github", "workflow": workflow, "name": "Release", "problems": [],
      "approval": "changed", "hash": "new-hash",
      "origin": ["kind": "github", "url": "https://github.com/acme/workflows/blob/main/release.yaml"],
      "file": "/Users/me/.kettu/workflows/release.yaml", "addedAt": 10, "approvedAt": 100, "changedAt": 250,
      "pins": [:],
    ]
    let full: WorkflowFile = try JSONValue.object([
      "entry": entryJson,
      "text": "format: 1\nname: Release v2\n",
      "approved": [
        "hash": "old-hash",
        "text": "format: 1\nname: Release\n",
        "workflow": workflow,
        "approvedAt": 100,
        "changedAt": 250,
      ],
    ]).decode()
    #expect(full.entry.approval == .changed && full.entry.approvedAt == 100 && full.entry.changedAt == 250)
    #expect(full.text == "format: 1\nname: Release v2\n")
    #expect(full.approved?.hash == "old-hash")
    #expect(full.approved?.text == "format: 1\nname: Release\n")
    #expect(full.approved?.workflow?.name == "Feature development")
    #expect(full.approved?.approvedAt == 100 && full.approved?.changedAt == 250)

    // A legacy approval record has no saved copy or approval time, and an older host omits `approved` altogether.
    let legacy: WorkflowFile = try JSONValue.object([
      "entry": entryJson,
      "text": "format: 1\n",
      "approved": [
        "hash": "old-hash",
        "text": nil,
        "workflow": nil,
        "approvedAt": nil,
        "changedAt": 250,
      ],
    ]).decode()
    #expect(legacy.approved?.hash == "old-hash" && legacy.approved?.text == nil && legacy.approved?.workflow == nil)
    #expect(legacy.approved?.approvedAt == nil && legacy.approved?.changedAt == 250)

    let olderHost: WorkflowFile = try JSONValue.object(["entry": entryJson, "text": "format: 1\n"]).decode()
    #expect(olderHost.approved == nil && olderHost.text == "format: 1\n")
  }

  @Test func readsTheChecksOfAReportCard() throws {
    let checks: [CheckLine] = try JSONValue.array([
      ["check": "outcome", "ok": true, "detail": nil], ["check": "document", "ok": false, "detail": "No document"],
    ]).decode()
    #expect(checks.map(\.ok) == [true, false] && checks[1].detail == "No document")
    let next: CheckNext = try JSONValue.object(["kind": "start", "steps": ["build", "test"]]).decode()
    #expect(next == .start(steps: ["build", "test"]))
  }
}

@Suite struct TaskList {
  @Test func followsTheTaskEventsAndKeepsThemInTheSavedLists() throws {
    var cache = HostCache()
    cache.apply(try HostEvent(json: ["type": "task.changed", "task": taskView()]))
    #expect(cache.tasks["t-0123456789ab"]?.needsYou == true)

    let restored = try JSONDecoder().decode(CachedLists.self, from: JSONEncoder().encode(cache.cached()))
    var again = HostCache()
    again.load(restored)
    #expect(again.tasks.keys.sorted() == ["t-0123456789ab"])

    cache.apply(try HostEvent(json: ["type": "task.removed", "taskId": "t-0123456789ab"]))
    #expect(cache.tasks.isEmpty)
  }

  @Test func keepsStepSessionsTheSessionListLeavesOut() throws {
    let ref: JSONValue = ["taskId": "t-0123456789ab", "stepId": "build", "roundId": "r2"]
    let step: SessionSummary = try session(origin: "task", task: ref).decode()
    var cache = HostCache()
    cache.load(sessions: [], projects: [], agents: [], agentOptions: [])
    cache.load(tasks: [try taskView().decode()])
    cache.add(sessions: [step])
    #expect(cache.summaries["s-build"]?.task?.taskId == "t-0123456789ab")

    // A reload lists no step sessions, so those known stay; their task going takes them with it.
    cache.load(sessions: [], projects: [], agents: [], agentOptions: [])
    #expect(cache.summaries["s-build"] != nil)
    cache.apply(try HostEvent(json: ["type": "task.removed", "taskId": "t-0123456789ab"]))
    #expect(cache.summaries["s-build"] == nil)

    cache.add(sessions: [step])
    cache.load(tasks: [])
    #expect(cache.summaries.isEmpty)
  }

  @Test func readsListsSavedBeforeTasks() throws {
    let saved = try JSONEncoder().encode(
      CachedLists(savedAt: .now, sessions: [], projects: [], agents: [], agentOptions: []))
    var old = try #require(try JSONSerialization.jsonObject(with: saved) as? [String: Any])
    old["tasks"] = nil
    let lists = try JSONDecoder().decode(CachedLists.self, from: JSONSerialization.data(withJSONObject: old))
    var cache = HostCache()
    cache.load(lists)
    #expect(cache.tasks.isEmpty && cache.loaded)
  }
}

@Suite struct TaskRequests {
  @Test func startsATaskWithOnlyTheFieldsChosen() async throws {
    let channel = RecordingChannel(["tasks.start": taskView()])
    let client = HostClient(channel: channel)
    _ = try await client.startTask(
      TaskStart(
        projectPath: "/Users/me/habit-tracker", workflowId: "feature-development", text: "Add an export shortcut",
        pace: .quick, agentId: "claude-code", options: ["model": .string("opus"), "fast": .bool(true)],
        pins: ["ship": StepPick(agentId: "claude-code", model: "sonnet", effort: nil)],
        worktree: .init(base: "main", branch: nil), fromSession: "s-parent"))
    let params = try #require(channel.requests.first?.params)
    #expect(channel.requests.first?.method == "tasks.start")
    #expect(params["pace"] == "quick" && params["title"] == nil && params["paceReason"] == nil)
    #expect(params["options"] == ["model": "opus", "fast": true])
    // A pick names the agent's own model or effort with null, which the host requires.
    #expect(params["pins"] == ["ship": ["agentId": "claude-code", "model": "sonnet", "effort": nil]])
    #expect(params["worktree"] == ["base": "main"] && params["from"] == ["sessionId": "s-parent"])
  }

  @Test func sendsAutoAndTheDefaultAsNull() async throws {
    let channel = RecordingChannel(["tasks.pin": taskView(), "workflows.setSettings": ["suggest": true, "agents": []]])
    let client = HostClient(channel: channel)
    _ = try await client.pinStep(taskId: "t-0123456789ab", stepId: "review", pick: nil)
    _ = try await client.setWorkflowSettings(autoPick: ["codex": nil, "claude-code": true])
    #expect(channel.requests[0].params == ["taskId": "t-0123456789ab", "stepId": "review", "pick": nil])
    #expect(channel.requests[1].params == ["autoPick": ["codex": nil, "claude-code": true]])
  }

  @Test func leavesOutANoteNotWritten() async throws {
    let channel = RecordingChannel(["tasks.review": taskView()])
    _ = try await HostClient(channel: channel).reviewRound(taskId: "t-1", roundId: "r1", approve: true, note: nil)
    #expect(channel.requests[0].params == ["taskId": "t-1", "roundId": "r1", "approve": true])
  }

  @Test func readsAWorkflowWithItsApprovedSnapshot() async throws {
    let channel = RecordingChannel([
      "workflows.read": [
        "entry": [
          "id": "release", "source": "user", "workflow": workflow, "name": "Release", "problems": [],
          "approval": "changed", "hash": "new-hash", "origin": nil,
          "file": "/Users/me/.kettu/workflows/release.yaml", "addedAt": 10, "approvedAt": 100, "changedAt": 200,
          "pins": [:],
        ],
        "text": "format: 1\nname: Release v2\n",
        "approved": [
          "hash": "old-hash",
          "text": "format: 1\nname: Release\n",
          "workflow": nil,
          "approvedAt": 100,
          "changedAt": 200,
        ],
      ]
    ])
    let file = try await HostClient(channel: channel).workflow("release")
    #expect(channel.requests.first?.method == "workflows.read")
    #expect(channel.requests.first?.params == ["workflowId": "release"])
    #expect(file.entry.approvedAt == 100 && file.entry.changedAt == 200)
    #expect(file.approved?.hash == "old-hash" && file.approved?.text == "format: 1\nname: Release\n")
  }

  @Test func togglesWorkflowEnabledState() async throws {
    let disabledEntry: JSONValue = [
      "id": "feature-development", "source": "official", "workflow": workflow, "name": "Feature development",
      "problems": [], "approval": "official", "hash": "h1", "origin": nil,
      "file": "/Users/me/.kettu/workflows/feature-development.yaml", "addedAt": 10, "pins": [:], "enabled": false,
    ]
    let channel = RecordingChannel(["workflows.setEnabled": disabledEntry])
    let updated = try await HostClient(channel: channel).setWorkflowEnabled("feature-development", enabled: false)
    #expect(channel.requests.first?.method == "workflows.setEnabled")
    #expect(channel.requests.first?.params == ["workflowId": "feature-development", "enabled": false])
    #expect(updated.enabled == false && !updated.isEnabled && !updated.usable)
  }
}
