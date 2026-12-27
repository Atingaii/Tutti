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

private enum WorkflowFixtureError: Error { case missingRound }

// A card as `SuggestionService.view` sends it: `pace` and `paceReason` only for a record that has
// them, and no `device` until a paired device answered.
private func suggestionFields(answer: JSONValue = ["kind": "waiting"]) -> JSONObject {
  [
    "id": "wfs-abcdefgh2345", "sessionId": "s-parent", "purpose": "start",
    "source": ["kind": "library", "workflowId": "feature-development"], "workflow": workflow,
    "hash": "abc123", "approves": false, "task": "Add an export shortcut.", "title": nil, "agentId": "codex",
    "tools": [
      [
        "kind": "mcp", "ref": "github", "title": "github", "description": nil, "server": nil, "skill": nil,
        "setup": "none",
      ]
    ],
    "facts": ["pastMs": nil, "runs": 0, "worktree": true], "answer": answer, "createdAt": 1_000,
  ]
}

@Suite struct WorkflowSuggestionDecoding {
  @Test func readsACardWithoutAPaceFromTheListAndItsEvent() async throws {
    let channel = RecordingChannel(["workflows.suggestions": [.object(suggestionFields())]])
    let listed = try await HostClient(channel: channel).workflowSuggestions("s-parent")
    #expect(listed.map(\.id) == ["wfs-abcdefgh2345"])
    #expect(listed.first?.pace == nil && listed.first?.paceReason == nil && listed.first?.answer == .waiting)
    let event = WorkflowSuggestion(
      event: ["type": "workflows.suggestion", "suggestion": .object(suggestionFields())])
    #expect(event == listed.first)
  }

  @Test func readsThePaceAnOlderHostSends() throws {
    var fields = suggestionFields()
    fields["pace"] = "thorough"
    fields["paceReason"] = "It touches sign-in."
    let card: WorkflowSuggestion = try JSONValue.object(fields).decode()
    #expect(card.pace == .thorough && card.paceReason == "It touches sign-in.")
  }

  @Test(
    arguments: [
      ["kind": "superseded", "replacedBy": "wfs-bcdefgha3456", "at": 2_000],
      ["kind": "revoked", "by": "agent", "reason": "The task changed.", "at": 2_000],
    ] as [JSONValue])
  func aWithdrawnCardReadsButNoLongerWaits(_ answer: JSONValue) throws {
    let card: WorkflowSuggestion = try JSONValue.object(suggestionFields(answer: answer)).decode()
    #expect(card.answer == .unknown)
  }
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
    #expect(task.needs == [.asking(stepId: "build", roundId: "r2", sessionId: "s-build", question: nil), .unknown])
    #expect(task.from?.sessionId == "s-parent")
  }

  @Test func readsATaskFromAHostThatOmitsPace() throws {
    guard case .object(var fields) = taskView() else { return }
    fields["pace"] = nil
    fields["paceReason"] = nil
    let task: TaskView = try JSONValue.object(fields).decode()
    #expect(task.pace == nil && task.paceReason == nil && task.title == "Export shortcut")
  }

  @Test func readsTheCircuitBreakersNeedAndAStepsHandedFiles() throws {
    guard case .object(var fields) = taskView(), case .array(var rounds)? = fields["rounds"],
      case .object(var round) = rounds[0]
    else { return }
    round["deliverables"] = [
      ["kind": "file", "title": "Coverage", "detail": nil, "path": "/tmp/coverage.csv"],
      ["kind": "something_new"],
    ]
    rounds[0] = .object(round)
    fields["rounds"] = .array(rounds)
    fields["needs"] = [["kind": "circuit_breaker", "stepId": "build", "reason": "max_rounds"]]
    let task: TaskView = try JSONValue.object(fields).decode()
    #expect(task.needs == [.paused(stepId: "build", limit: nil)])
    #expect(task.rounds[0].handedFiles == [.file(title: "Coverage", detail: nil, path: "/tmp/coverage.csv")])
    #expect(task.rounds(leadingTo: "build").map(\.id) == ["r1"])
    #expect(task.rounds(leadingTo: "plan").isEmpty)
  }

  /// Fields the page can do without, left out or null as a later host may, as `pace` was.
  @Test(arguments: ["pins", "notes", "arrows", "waiting", "workflowHash", "locales", "description", "asking"])
  func readsATaskWithoutAFieldThePageCanDoWithout(field: String) throws {
    guard case .object(var fields) = taskView() else { return }
    for absent in [JSONValue?.none, JSONValue.null] {
      switch field {
      case "locales", "description":
        guard case .object(var flow)? = fields["workflow"] else { return }
        flow[field] = absent
        fields["workflow"] = .object(flow)
      case "asking":
        guard case .array(var rounds)? = fields["rounds"], case .object(var round) = rounds[0] else { return }
        round[field] = absent
        rounds[0] = .object(round)
        fields["rounds"] = .array(rounds)
      default: fields[field] = absent
      }
      let task: TaskView = try JSONValue.object(fields).decode()
      #expect(task.title == "Export shortcut" && task.rounds.count == 2)
    }
  }

  @Test func leavesOutANeedOrWaitingStepItCannotReadAndKeepsTheRest() throws {
    guard case .object(var fields) = taskView() else { return }
    fields["needs"] = [
      ["kind": "review", "stepId": "build"],
      ["kind": "person", "stepId": "build", "roundId": "r2"],
    ]
    fields["waiting"] = [["stepId": "review"]]
    let task: TaskView = try JSONValue.object(fields).decode()
    #expect(task.needs == [.person(stepId: "build", roundId: "r2")] && task.waiting.isEmpty)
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

  /// A `you_review` step that hands in a note reaches review with no document, files or links.
  private func noteOnlyReview(note: JSONValue) throws -> TaskView {
    var view = try #require(taskView().objectValue)
    guard case .array(var rounds)? = view["rounds"], var round = rounds[1].objectValue else {
      throw WorkflowFixtureError.missingRound
    }
    round["state"] = "reviewing"
    round["endedAt"] = 4_000
    round["outcome"] = "Built"
    round["note"] = note
    round["document"] = nil
    round["deliverables"] = []
    round["asking"] = false
    round["sentBack"] = nil
    rounds[1] = .object(round)
    view["rounds"] = .array(rounds)
    view["needs"] = [["kind": "review", "stepId": "build", "roundId": "r2"]]
    return try JSONValue.object(view).decode()
  }

  @Test func readsTheWorktreesAnEndedTaskKept() throws {
    guard case .object(var fields) = taskView() else { return }
    #expect(try JSONValue.object(fields).decode(as: TaskView.self).keptWorktrees == nil)
    let holds: JSONValue = [
      ["repo": "/p", "path": "/w/2", "why": "uncommitted", "count": 3],
      ["repo": "/q", "path": "/w/2/q", "why": "failed", "message": "locked"],
    ]
    fields["keptWorktrees"] = [
      ["lane": "l2", "path": "/w/2", "branch": "kettu/x-2", "holds": holds],
      [
        "lane": "l3", "path": "/w/3", "branch": "kettu/x-3", "holds": [["repo": "/p", "path": "/w/3", "why": "later"]],
      ],
      ["lane": "l4"],
    ]
    let kept = try JSONValue.object(fields).decode(as: TaskView.self).keptWorktrees
    // One it cannot read is left out rather than failing the page, and a reason it does not know
    // counts as one that could not be checked.
    #expect(kept?.map(\.lane) == ["l2", "l3"])
    #expect(kept?.first?.holds.map(\.why) == [.uncommitted, .failed])
    #expect(kept?.first?.holds.first?.count == 3 && kept?.first?.isUnchecked == false)
    #expect(kept?.last?.isUnchecked == true)
  }

  @Test func readsANoteOnlyRoundWaitingForReview() throws {
    let withNote = try noteOnlyReview(note: "Shipped the shortcut; nothing else to attach.")
    #expect(withNote.needs == [.review(stepId: "build", roundId: "r2")])
    #expect(withNote.rounds[1].isNoteOnlyReview)
    #expect(withNote.rounds[1].note == "Shipped the shortcut; nothing else to attach.")
    // Without a note the round still waits for the person.
    let bare = try noteOnlyReview(note: nil)
    #expect(bare.needs == [.review(stepId: "build", roundId: "r2")])
    #expect(bare.rounds[1].note == nil && bare.rounds[1].document == nil)
    // An artifact-backed round keeps its document.
    let documented: TaskView = try taskView().decode()
    #expect(documented.rounds[0].document?.artifactId == "art_1" && !documented.rounds[0].isNoteOnlyReview)
    #expect(!documented.rounds[1].isNoteOnlyReview)
  }

  @Test func reviewsANoteOnlyRoundWithoutADocument() async throws {
    let channel = RecordingChannel(["tasks.review": taskView()])
    let client = HostClient(channel: channel)
    _ = try await client.reviewRound(taskId: "t-1", roundId: "r2", approve: true, note: nil)
    _ = try await client.reviewRound(taskId: "t-1", roundId: "r2", approve: false, note: "Add the empty case.")
    #expect(channel.requests[0].params == ["taskId": "t-1", "roundId": "r2", "approve": true])
    #expect(
      channel.requests[1].params == [
        "taskId": "t-1", "roundId": "r2", "approve": false, "note": "Add the empty case.",
      ])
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

@Suite struct WorkflowUsabilityAndSelection {
  private func makeEntry(
    id: String,
    source: String = "user",
    approval: String = "approved",
    enabled: Bool? = true,
    readable: Bool = true,
    problems: [JSONValue] = []
  ) throws -> WorkflowEntry {
    var json: JSONObject = [
      "id": .string(id), "source": .string(source), "workflow": readable ? workflow : .null,
      "name": .string(id), "problems": .array(problems), "approval": .string(approval),
      "hash": .string("hash-\(id)"), "origin": .null, "file": .string("/Users/me/.kettu/workflows/\(id).yaml"),
      "addedAt": 10, "pins": [:],
    ]
    if let enabled { json["enabled"] = .bool(enabled) }
    return try JSONValue.object(json).decode()
  }

  private func isolatedDefaults() -> (defaults: UserDefaults, suite: String) {
    let suite = "KettuKitTests.WorkflowChoice.\(UUID().uuidString)"
    let defaults = UserDefaults(suiteName: suite)!
    defaults.removePersistentDomain(forName: suite)
    return (defaults, suite)
  }

  @Test func blockMatchesUsableForEnabledEntriesAndUnknownApproval() throws {
    let official = try makeEntry(id: "official", source: "official", approval: "official", enabled: true)
    let legacyApproved = try makeEntry(id: "legacy", approval: "approved", enabled: nil)
    let disabled = try makeEntry(id: "disabled", source: "official", approval: "official", enabled: false)
    let pending = try makeEntry(id: "pending", approval: "pending", enabled: true)
    let changed = try makeEntry(id: "changed", approval: "changed", enabled: true)
    let unknownApproval = try makeEntry(id: "future", approval: "quarantined", enabled: true)
    let unreadable = try makeEntry(id: "unreadable", approval: "approved", enabled: true, readable: false)
    let problematic = try makeEntry(
      id: "problematic", approval: "approved", enabled: true,
      problems: [["at": "steps[0]", "message": "Invalid step"]])

    #expect(official.usable && official.block == nil)
    #expect(legacyApproved.isEnabled && legacyApproved.usable && legacyApproved.block == nil)
    #expect(!disabled.isEnabled && !disabled.usable && disabled.block == nil)
    #expect(!pending.usable && pending.block == .pending && pending.block?.waits == true)
    #expect(!changed.usable && changed.block == .changed && changed.block?.waits == true)
    #expect(
      unknownApproval.approval == .unknown && !unknownApproval.usable
        && unknownApproval.block == .unavailable && unknownApproval.block?.waits == false)
    #expect(!unreadable.usable && unreadable.block == .unreadable && unreadable.block?.waits == false)
    #expect(!problematic.usable && problematic.block == .problems && problematic.block?.waits == false)

    for entry in [official, legacyApproved, disabled, pending, changed, unknownApproval, unreadable, problematic] {
      #expect(entry.usable == (entry.isEnabled && entry.block == nil))
    }
  }

  @Test func menuFilteringHidesDisabledAndKeepsEnabledBlockedRows() throws {
    let entries = try [
      makeEntry(id: "disabled-official", source: "official", approval: "official", enabled: false),
      makeEntry(id: "unknown-approval", approval: "revoked", enabled: true),
      makeEntry(id: "pending-wf", approval: "pending", enabled: true),
      makeEntry(id: "disabled-pending", approval: "pending", enabled: false),
      makeEntry(id: "usable-official", source: "official", approval: "official", enabled: true),
      makeEntry(id: "usable-approved", approval: "approved", enabled: nil),
    ]

    #expect(
      WorkflowMenu.entries(from: entries).map(\.id) == [
        "unknown-approval", "pending-wf", "usable-official", "usable-approved",
      ])
    #expect(WorkflowMenu.usableEntries(from: entries).map(\.id) == ["usable-official", "usable-approved"])
  }

  @Test func defaultSelectionSkipsDisabledAndUnapprovedOrUnknownEntries() throws {
    let entries = try [
      makeEntry(id: "disabled-first", source: "official", approval: "official", enabled: false),
      makeEntry(id: "unknown-second", approval: "future_state", enabled: true),
      makeEntry(id: "pending-third", approval: "pending", enabled: true),
      makeEntry(id: "changed-fourth", approval: "changed", enabled: true),
      makeEntry(id: "unreadable-fifth", approval: "approved", enabled: true, readable: false),
      makeEntry(
        id: "problem-sixth", approval: "approved", enabled: true,
        problems: [["at": "steps", "message": "Empty"]]),
      makeEntry(id: "usable-seventh", approval: "approved", enabled: true),
    ]

    #expect(WorkflowMenu.defaultEntry(in: entries)?.id == "usable-seventh")
    #expect(WorkflowMenu.resolve(rememberedId: nil, in: entries)?.entry.id == "usable-seventh")
    #expect(WorkflowMenu.resolve(rememberedId: "disabled-first", in: entries)?.entry.id == "usable-seventh")
    #expect(WorkflowMenu.resolve(rememberedId: "unknown-second", in: entries)?.entry.id == "usable-seventh")

    let unusableOnly = Array(entries.dropLast())
    #expect(WorkflowMenu.defaultEntry(in: unusableOnly) == nil)
    #expect(WorkflowMenu.resolve(rememberedId: "disabled-first", in: unusableOnly) == nil)
  }

  @Test func chooseUsableRejectsUnusableWorkflowsAndAcceptsChatOrUsable() throws {
    let (defaults, suite) = isolatedDefaults()
    defer { defaults.removePersistentDomain(forName: suite) }

    let entries = try [
      makeEntry(id: "disabled", source: "official", approval: "official", enabled: false),
      makeEntry(id: "unknown", approval: "future_state", enabled: true),
      makeEntry(id: "pending", approval: "pending", enabled: true),
      makeEntry(id: "usable", approval: "approved", enabled: true),
    ]

    var choice = WorkflowChoice(defaults: defaults)
    let acceptedDisabled = choice.chooseUsable("disabled", host: "h1", project: "/p1", entries: entries)
    let acceptedUnknown = choice.chooseUsable("unknown", host: "h1", project: "/p1", entries: entries)
    let acceptedPending = choice.chooseUsable("pending", host: "h1", project: "/p1", entries: entries)
    let acceptedMissing = choice.chooseUsable("missing", host: "h1", project: "/p1", entries: entries)
    #expect(!acceptedDisabled && !acceptedUnknown && !acceptedPending && !acceptedMissing)
    #expect(choice.chosen(host: "h1", project: "/p1") == nil)

    let acceptedUsable = choice.chooseUsable("usable", host: "h1", project: "/p1", entries: entries)
    #expect(acceptedUsable)
    #expect(WorkflowChoice(defaults: defaults).chosen(host: "h1", project: "/p1") == "usable")

    let acceptedChat = choice.chooseUsable(nil, host: "h1", project: "/p1", entries: entries)
    #expect(acceptedChat)
    #expect(WorkflowChoice(defaults: defaults).chosen(host: "h1", project: "/p1") == nil)
  }

  @Test func selectForWorkflowModeRecoversStaleDisabledAndUnknownChoices() throws {
    let (defaults, suite) = isolatedDefaults()
    defer { defaults.removePersistentDomain(forName: suite) }

    let disabled = try makeEntry(id: "wf-disabled", source: "official", approval: "official", enabled: false)
    let unknown = try makeEntry(id: "wf-unknown", approval: "held", enabled: true)
    let usable = try makeEntry(id: "wf-usable", approval: "approved", enabled: true)

    // Fresh project skips disabled and unknown entries when selecting a default workflow.
    var choice = WorkflowChoice(defaults: defaults)
    let picked = choice.selectForWorkflowMode(host: "h1", project: "/p1", entries: [disabled, unknown, usable])
    #expect(picked?.id == "wf-usable")
    #expect(WorkflowChoice(defaults: defaults).chosen(host: "h1", project: "/p1") == "wf-usable")

    // Previously persisted choice becoming disabled falls back and updates persistence.
    choice.choose("wf-disabled", host: "h1", project: "/p2")
    let recovered = choice.selectForWorkflowMode(host: "h1", project: "/p2", entries: [disabled, unknown, usable])
    #expect(recovered?.id == "wf-usable")
    #expect(WorkflowChoice(defaults: defaults).chosen(host: "h1", project: "/p2") == "wf-usable")

    // Previously persisted choice with unknown approval and no usable fallback is cleared.
    choice.choose("wf-unknown", host: "h1", project: "/p3")
    let none = choice.selectForWorkflowMode(
      host: "h1", project: "/p3", entries: [disabled, unknown], loaded: true, error: nil)
    #expect(none == nil)
    #expect(WorkflowChoice(defaults: defaults).chosen(host: "h1", project: "/p3") == nil)

    // Before the library loads or after an empty fetch error, a persisted choice is not wiped.
    choice.choose("wf-usable", host: "h1", project: "/p4")
    let beforeLoad = choice.selectForWorkflowMode(host: "h1", project: "/p4", entries: [], loaded: false)
    #expect(beforeLoad == nil)
    #expect(WorkflowChoice(defaults: defaults).chosen(host: "h1", project: "/p4") == "wf-usable")
    let onError = choice.selectForWorkflowMode(
      host: "h1", project: "/p4", entries: [], loaded: true, error: "offline")
    #expect(onError == nil)
    #expect(WorkflowChoice(defaults: defaults).chosen(host: "h1", project: "/p4") == "wf-usable")
  }

  @Test func reconcileRecoversPersistedWorkflowAcrossLibraryUpdates() throws {
    let (defaults, suite) = isolatedDefaults()
    defer { defaults.removePersistentDomain(forName: suite) }

    var choice = WorkflowChoice(defaults: defaults)
    choice.choose("wf-a", host: "h1", project: "/p1")
    choice.choose("wf-other", host: "h1", project: "/p2")

    // Not loaded yet: keep persisted choice untouched.
    let whileLoading = choice.reconcile(host: "h1", project: "/p1", entries: [], loaded: false)
    #expect(whileLoading == "wf-a")
    #expect(WorkflowChoice(defaults: defaults).chosen(host: "h1", project: "/p1") == "wf-a")

    // Transient error with empty entries: keep persisted choice untouched.
    let onError = choice.reconcile(host: "h1", project: "/p1", entries: [], loaded: true, error: "timeout")
    #expect(onError == "wf-a")
    #expect(WorkflowChoice(defaults: defaults).chosen(host: "h1", project: "/p1") == "wf-a")

    // wf-a gets disabled on host: recover to usable wf-b without touching /p2.
    let disabledA = try makeEntry(id: "wf-a", approval: "approved", enabled: false)
    let usableB = try makeEntry(id: "wf-b", approval: "approved", enabled: true)
    let recovered = choice.reconcile(host: "h1", project: "/p1", entries: [disabledA, usableB], loaded: true)
    #expect(recovered == "wf-b")
    #expect(WorkflowChoice(defaults: defaults).chosen(host: "h1", project: "/p1") == "wf-b")
    #expect(WorkflowChoice(defaults: defaults).chosen(host: "h1", project: "/p2") == "wf-other")

    // wf-b later transitions to an unknown approval state with no usable fallback: clear stale choice.
    let unknownB = try makeEntry(id: "wf-b", approval: "suspended", enabled: true)
    let cleared = choice.reconcile(host: "h1", project: "/p1", entries: [disabledA, unknownB], loaded: true)
    #expect(cleared == nil)
    #expect(WorkflowChoice(defaults: defaults).chosen(host: "h1", project: "/p1") == nil)
    #expect(WorkflowChoice(defaults: defaults).chosen(host: "h1", project: "/p2") == "wf-other")

    // A project with no persisted choice stays nil (Chat mode).
    let chatProject = choice.reconcile(host: "h1", project: "/p3", entries: [usableB], loaded: true)
    #expect(chatProject == nil)
    #expect(WorkflowChoice(defaults: defaults).chosen(host: "h1", project: "/p3") == nil)
  }
}

@Suite struct TaskRecoveries {
  private func need(_ fields: JSONValue) throws -> TaskNeed { try fields.decode() }

  private func stuck(_ reason: String) throws -> TaskNeed {
    try need(["kind": "stuck", "stepId": "build", "roundId": "r2", "reason": .string(reason)])
  }

  private func blocked(_ reason: JSONValue) throws -> BlockedReason {
    guard case .blocked(_, let reason) = try need(["kind": "blocked", "stepId": "build", "reason": reason]) else {
      return .unknown
    }
    return reason
  }

  @Test(arguments: [("max_rounds", TaskRecovery.extendRounds(5)), ("max_duration", .extendMinutes(30))])
  func offersToContinueATaskPausedAtItsLimit(kind: String, recovery: TaskRecovery) throws {
    let paused = try need([
      "kind": "circuit_breaker", "stepId": "build", "reason": .string(kind), "rounds": 12, "elapsedMs": 90_000,
      "limit": 12,
    ])
    #expect(paused.recovery(hostVersion: "0.1.107") == recovery)
  }

  @Test func offersNothingForALimitTheComputerDoesNotDescribe() throws {
    let bare = try need(["kind": "circuit_breaker", "stepId": "build", "reason": "max_rounds"])
    #expect(bare == .paused(stepId: "build", limit: nil))
    #expect(bare.recovery(hostVersion: "0.1.107") == nil)
  }

  @Test func offersAStuckStepWhatItsReasonTakes() throws {
    #expect(try stuck("send_back_limit").recovery(hostVersion: "0.1.53") == .allowSendBack)
    #expect(try stuck("paths_outside").recovery(hostVersion: "0.1.100") == nil)
    #expect(try stuck("something_new").recovery(hostVersion: "0.0.0") == nil)
  }

  @Test(arguments: [nil, "0.1.9", "0.1.52"] as [String?])
  func offersAStuckStepNothingOnAComputerWithoutTheRequests(version: String?) throws {
    #expect(try stuck("send_back_limit").recovery(hostVersion: version) == nil)
  }

  @Test func readsWhyAStepIsBlockedAndWhetherRetryHelps() throws {
    #expect(try blocked(["kind": "tools", "missing": ["figma"]]) == .tools(missing: ["figma"]))
    #expect(try blocked(["kind": "host_offline", "host": "nas", "hostId": nil]) == .hostOffline(host: "nas"))
    #expect(try blocked(["kind": "host_unknown", "host": "nas"]) == .hostUnknown(host: "nas"))
    let project = try blocked(["kind": "project_unknown", "host": "nas", "project": "web"])
    #expect(project == .projectUnknown(host: "nas", project: "web") && project.canRetry)
    let pool = try blocked([
      "kind": "pool_unavailable", "empty": false, "issues": [["agentId": "codex", "model": "m", "why": "limit"]],
    ])
    #expect(pool == .poolUnavailable(empty: false, issues: [.init(agentId: "codex", model: "m", why: "limit")]))
    #expect(!pool.canRetry)
    #expect(
      try blocked(["kind": "pool_conflict", "conflict": "review"])
        == .poolConflict(conflict: "review", agentId: nil, model: nil))
  }

  @Test(arguments: ["tools", "host_offline", "host_unknown", "project_unknown", "pool_unavailable", "pool_conflict"])
  func keepsABlockedStepWhoseReasonLacksItsFields(kind: String) throws {
    #expect(try blocked(["kind": .string(kind)]) == .unknown)
  }
}

@Suite struct TaskRecoveryRequests {
  @Test func sendsOnlyWhatEachRequestTakes() async throws {
    let methods = ["tasks.extendCircuitBreaker", "tasks.extendSendBackLimit"]
    let channel = RecordingChannel(Dictionary(uniqueKeysWithValues: methods.map { ($0, taskView()) }))
    let client = HostClient(channel: channel)
    _ = try await client.extendCircuitBreaker(taskId: "t1", by: .extendRounds(5), note: nil)
    _ = try await client.extendCircuitBreaker(taskId: "t1", by: .extendMinutes(30), note: "go")
    _ = try await client.extendSendBackLimit(taskId: "t1", stepId: "build")
    #expect(channel.requests.map(\.method) == [methods[0], methods[0], methods[1]])
    #expect(
      channel.requests.map(\.params) == [
        ["taskId": "t1", "addRounds": 5], ["taskId": "t1", "addDurationMinutes": 30, "note": "go"],
        ["taskId": "t1", "stepId": "build"],
      ])
  }

  @Test func resolvesWorkflowStepTitleOnlyWhenTitleLocked() throws {
    let decoder = JSONDecoder()
    let unlocked = try decoder.decode(
      SessionTaskRef.self,
      from: Data(#"{"taskId":"t1","stepId":"build","roundId":"r1"}"#.utf8)
    )
    #expect(unlocked.titleLocked == nil)
    // Default composite session title must not replace the step name.
    #expect(unlocked.resolvedStepTitle(stepName: "Build", sessionTitle: "Export shortcut · Build") == "Build")
    #expect(
      unlocked.resolvedStepTitle(stepName: nil, sessionTitle: "Export shortcut · Build") == "Export shortcut · Build")

    let locked = try decoder.decode(
      SessionTaskRef.self,
      from: Data(#"{"taskId":"t1","stepId":"build","roundId":"r1","titleLocked":true}"#.utf8)
    )
    #expect(locked.titleLocked == true)
    #expect(locked.resolvedStepTitle(stepName: "Build", sessionTitle: "  Custom step name  ") == "Custom step name")
    #expect(locked.resolvedStepTitle(stepName: "Build", sessionTitle: "   ") == "Build")
  }
}
