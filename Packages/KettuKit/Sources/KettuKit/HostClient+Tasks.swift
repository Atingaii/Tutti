import Foundation

// Workflow tasks and the workflow library, as the agent host validates them
// (`src/agent-host/validate.ts`) and answers them (`src/shared/workflow.ts`).

extension HostClient {
  public func tasks() async throws -> [TaskSummary] { try await call("tasks.list") }

  public func task(_ taskId: String) async throws -> TaskView {
    try await call("tasks.get", ["taskId": .string(taskId)])
  }

  /// The sessions of the task's steps, which the session list leaves out.
  public func taskSessions(_ taskId: String) async throws -> [SessionSummary] {
    try await call("tasks.sessions", ["taskId": .string(taskId)])
  }

  public func startTask(_ start: TaskStart) async throws -> TaskView {
    try await call("tasks.start", try JSONValue(encoding: start))
  }

  /// Approves what a round handed in, or sends it back with the note and the document's open comments.
  public func reviewRound(taskId: String, roundId: String, approve: Bool, note: String?) async throws -> TaskView {
    var params: JSONObject = ["taskId": .string(taskId), "roundId": .string(roundId), "approve": .bool(approve)]
    if let note { params["note"] = .string(note) }
    return try await call("tasks.review", .object(params))
  }

  /// The person's outcome on a step the workflow gives them.
  public func answerStep(taskId: String, roundId: String, outcome: String, note: String?) async throws -> TaskView {
    var params: JSONObject = ["taskId": .string(taskId), "roundId": .string(roundId), "outcome": .string(outcome)]
    if let note { params["note"] = .string(note) }
    return try await call("tasks.answer", .object(params))
  }

  public func retryStep(taskId: String, stepId: String, note: String?) async throws -> TaskView {
    var params: JSONObject = ["taskId": .string(taskId), "stepId": .string(stepId)]
    if let note { params["note"] = .string(note) }
    return try await call("tasks.retry", .object(params))
  }

  /// Continues a task paused at its limit, with more rounds or minutes and a note for its agents.
  public func extendCircuitBreaker(taskId: String, by recovery: TaskRecovery, note: String?) async throws -> TaskView {
    var params: JSONObject = ["taskId": .string(taskId)]
    if case .extendRounds(let rounds) = recovery { params["addRounds"] = .int(rounds) }
    if case .extendMinutes(let minutes) = recovery { params["addDurationMinutes"] = .int(minutes) }
    if let note { params["note"] = .string(note) }
    return try await call("tasks.extendCircuitBreaker", .object(params))
  }

  public func extendSendBackLimit(taskId: String, stepId: String) async throws -> TaskView {
    try await call("tasks.extendSendBackLimit", ["taskId": .string(taskId), "stepId": .string(stepId)])
  }

  public func cancelTask(_ taskId: String) async throws -> TaskView {
    try await call("tasks.cancel", ["taskId": .string(taskId)])
  }

  /// A task that is not running, with its steps' sessions.
  public func deleteTask(_ taskId: String) async throws {
    try await send("tasks.delete", ["taskId": .string(taskId)])
  }

  /// What removing a worktree an ended task left on disk would lose.
  public func inspectTaskWorktree(taskId: String, lane: String) async throws -> WorktreeInspection {
    try await call("tasks.inspectWorktree", ["taskId": .string(taskId), "lane": .string(lane)])
  }

  /// Removes a worktree an ended task left on disk; refused with `conflict` when it changed since
  /// `inspected` was read.
  public func removeTaskWorktree(taskId: String, lane: String, inspected: WorktreeInspection) async throws
    -> TaskWorktreeRemoved
  {
    try await call(
      "tasks.removeWorktree",
      ["taskId": .string(taskId), "lane": .string(lane), "expected": inspected.expected])
  }

  /// Adds to the task for the step that works and the ones after it; the flow does not move.
  public func addTaskNote(_ taskId: String, text: String) async throws -> TaskView {
    try await call("tasks.note", ["taskId": .string(taskId), "text": .string(text)])
  }

  /// Who does a step for this task only; nil goes back to what the workflow's page says.
  public func pinStep(taskId: String, stepId: String, pick: StepPick?) async throws -> TaskView {
    try await call(
      "tasks.pin",
      [
        "taskId": .string(taskId), "stepId": .string(stepId),
        "pick": try pick.map { try JSONValue(encoding: $0) } ?? .null,
      ])
  }

  /// The changes given, applied together; the others stay as they are.
  /// `pinScope` is sent only together with `pinned == true` and `sidebarPins == true`.
  public func updateTask(
    _ taskId: String,
    title: String? = nil,
    pinned: Bool? = nil,
    pinScope: PinScope? = nil,
    archived: Bool? = nil,
    unread: Bool? = nil,
    sidebarPins: Bool = false
  ) async throws -> TaskView {
    let params = try PinWireParams.taskUpdatePin(
      taskId: taskId, title: title, pinned: pinned, pinScope: pinScope, archived: archived, unread: unread,
      sidebarPins: sidebarPins)
    return try await call("tasks.update", .object(params))
  }

  // The workflow library.

  public func workflows() async throws -> [WorkflowEntry] { try await call("workflows.list") }

  public func workflow(_ workflowId: String) async throws -> WorkflowFile {
    try await call("workflows.read", ["workflowId": .string(workflowId)])
  }

  /// Adds a workflow from a GitHub page or raw URL; it waits for approval.
  public func addWorkflow(url: String) async throws -> WorkflowEntry {
    try await call("workflows.add", ["kind": "url", "url": .string(url)])
  }

  /// Adds a workflow from a file's text; it waits for approval.
  public func addWorkflow(fileName: String, text: String) async throws -> WorkflowEntry {
    try await call("workflows.add", ["kind": "file", "name": .string(fileName), "text": .string(text)])
  }

  /// Reads a GitHub workflow again; a changed file waits for approval again.
  public func refreshWorkflow(_ workflowId: String) async throws -> WorkflowRefresh {
    try await call("workflows.update", ["workflowId": .string(workflowId)])
  }

  /// Approves the content the user was shown, which `hash` names.
  public func approveWorkflow(_ workflowId: String, hash: String) async throws -> WorkflowEntry {
    try await call("workflows.approve", ["workflowId": .string(workflowId), "hash": .string(hash)])
  }

  public func removeWorkflow(_ workflowId: String) async throws {
    try await send("workflows.remove", ["workflowId": .string(workflowId)])
  }

  /// Who does a step for every task of the workflow; nil goes back to Auto.
  public func pinWorkflowStep(workflowId: String, stepId: String, pick: StepPick?) async throws -> WorkflowEntry {
    try await call(
      "workflows.pin",
      [
        "workflowId": .string(workflowId), "stepId": .string(stepId),
        "pick": try pick.map { try JSONValue(encoding: $0) } ?? .null,
      ])
  }

  /// Turns a workflow on or off in the workflow menu without deleting its file.
  public func setWorkflowEnabled(_ workflowId: String, enabled: Bool) async throws -> WorkflowEntry {
    try await call("workflows.setEnabled", ["workflowId": .string(workflowId), "enabled": .bool(enabled)])
  }

  public func workflowSettings() async throws -> WorkflowSettings { try await call("workflows.settings") }

  /// `autoPick` by agent; a nil value goes back to the default, subscriptions on and API keys off.
  public func setWorkflowSettings(suggest: Bool? = nil, autoPick: [String: Bool?]? = nil) async throws
    -> WorkflowSettings
  {
    var params: JSONObject = [:]
    if let suggest { params["suggest"] = .bool(suggest) }
    if let autoPick { params["autoPick"] = .object(autoPick.mapValues { $0.map(JSONValue.bool) ?? .null }) }
    return try await call("workflows.setSettings", .object(params))
  }
}
