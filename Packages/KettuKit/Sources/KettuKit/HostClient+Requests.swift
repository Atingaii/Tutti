import Foundation

/// Answers to the thread's requests besides permissions: each goes to the host by its entry, and
/// the first answer from any window or device counts. One answered already throws `not_found`.
extension HostClient {
  /// Accepts or declines an agent's proposed write to global memory.
  public func answerMemory(_ sessionId: String, entryId: String, remember: Bool) async throws {
    try await send(
      "sessions.answerMemory",
      [
        "sessionId": .string(sessionId), "entryId": .string(entryId),
        "decision": .string(remember ? "remember" : "skip"),
      ])
  }

  /// Takes an agent's project memory write back, while the entry is as that write left it.
  public func undoMemory(_ sessionId: String, entryId: String) async throws {
    try await send("sessions.undoMemory", ["sessionId": .string(sessionId), "entryId": .string(entryId)])
  }

  /// Done or Skip on a step the agent asked the user to do.
  public func answerControlAsk(_ sessionId: String, entryId: String, outcome: ControlAskEntry.Answer) async throws {
    try await send(
      "control.answerAsk",
      ["sessionId": .string(sessionId), "entryId": .string(entryId), "outcome": .string(outcome.rawValue)])
  }

  /// Answers the card holding the hooks a session's folder declares.
  public func answerProjectHooks(_ sessionId: String, entryId: String, choice: ProjectHooksEntry.Choice)
    async throws
  {
    try await send(
      "sessions.answerProjectHooks",
      ["sessionId": .string(sessionId), "entryId": .string(entryId), "decision": .string(choice.rawValue)])
  }

  /// What became of a problem report the agent drafted, once it was sent, saved or dropped.
  public func answerReport(_ sessionId: String, entryId: String, outcome: ProblemReportEntry.Outcome) async throws {
    try await send(
      "sessions.answerReport", ["sessionId": .string(sessionId), "entryId": .string(entryId), "outcome": outcome.json])
  }

  /// Publish (or Unlist) or Not now on a Marketplace card. A new listing takes who sees it, a new
  /// version its notes and a first publish the publisher name; the host refuses a name the
  /// service does not take, with the reason.
  public func answerPublish(
    _ sessionId: String, entryId: String, decision: MarketPublishEntry.Decision,
    visibility: MarketPublishEntry.Visibility? = nil, notes: String? = nil, handle: String? = nil
  ) async throws {
    var params: JSONObject = [
      "sessionId": .string(sessionId), "entryId": .string(entryId), "decision": .string(decision.rawValue),
    ]
    if decision == .confirm {
      if let visibility { params["visibility"] = .string(visibility.rawValue) }
      if let notes { params["notes"] = .string(notes) }
      if let handle { params["handle"] = .string(handle) }
    }
    try await send("market.answerPublish", .object(params))
  }

  /// Submits an MCP server's form; fields left empty are not sent.
  public func respondWithValues(_ sessionId: String, requestId: String, values: [String: FormValue]) async throws {
    try await send(
      "permissions.respond",
      [
        "sessionId": .string(sessionId), "requestId": .string(requestId),
        "values": .object(values.mapValues(\.json)),
      ])
  }

  /// Answers a session's first use of a desktop app on the host.
  public func answerComputerApp(_ sessionId: String, entryId: String, choice: HostRequestEntry.AppChoice)
    async throws
  {
    try await send(
      "computer.answerApp",
      ["sessionId": .string(sessionId), "entryId": .string(entryId), "decision": .string(choice.rawValue)])
  }

  /// Not now on a computer use setup card: the call that waits on it fails.
  public func declineComputerSetup(_ sessionId: String, entryId: String) async throws {
    try await send("computer.declineSetup", ["sessionId": .string(sessionId), "entryId": .string(entryId)])
  }

  /// Not now on a macOS file access request card: declines the blocking `request_file_access` call.
  public func declineFileAccess(_ sessionId: String, entryId: String) async throws {
    try await send("fileAccess.decline", ["sessionId": .string(sessionId), "entryId": .string(entryId)])
  }

  /// Dismisses a non-blocking turn-end file access fallback hint card.
  public func dismissFileAccessFallback(_ sessionId: String, entryId: String) async throws {
    try await send("fileAccess.dismissFallback", ["sessionId": .string(sessionId), "entryId": .string(entryId)])
  }

  /// Answers a new site the session's browser on the host wants to open.
  public func answerBrowserOrigin(_ sessionId: String, entryId: String, choice: HostRequestEntry.SiteChoice)
    async throws
  {
    try await send(
      "browser.answerOrigin",
      ["sessionId": .string(sessionId), "entryId": .string(entryId), "decision": .string(choice.rawValue)])
  }

  /// Takes back the allow a session's agent has for a device, so its next use asks again.
  public func revokeDeviceAccess(_ sessionId: String, deviceId: String) async throws {
    try await send("devices.revokeAccess", ["sessionId": .string(sessionId), "deviceId": .string(deviceId)])
  }

  /// Change or Don't change on a settings change card. Hosts before 0.1.14 throw `unknown_method`.
  public func answerSettingsChange(_ sessionId: String, entryId: String, decision: SettingsChangeEntry.Decision)
    async throws
  {
    try await send(
      "settings.answerChange",
      ["sessionId": .string(sessionId), "entryId": .string(entryId), "decision": .string(decision.rawValue)])
  }

  /// Undo on a settings line: the rows go back to what they were. Refused with `conflict` once one
  /// of them changed again since. Hosts before 0.1.14 throw `unknown_method`.
  public func undoSettingsChange(_ sessionId: String, entryId: String) async throws {
    try await send("settings.undoChange", ["sessionId": .string(sessionId), "entryId": .string(entryId)])
  }

  /// Answers an agent's request to use a terminal or tab the user opened. Hosts before 0.1.14 throw
  /// `unknown_method`.
  public func answerSurfaceAccess(_ sessionId: String, entryId: String, choice: SurfaceAccessEntry.Choice)
    async throws
  {
    try await send(
      "surfaces.answerAccess",
      ["sessionId": .string(sessionId), "entryId": .string(entryId), "decision": .string(choice.rawValue)])
  }

  /// Takes back the use of a terminal the user opened from the session's agent, which asks again.
  /// Hosts before 0.1.14 throw `unknown_method`.
  public func revokeTerminalAccess(_ sessionId: String, terminalId: String) async throws {
    try await send("terminals.revokeAccess", ["sessionId": .string(sessionId), "terminalId": .string(terminalId)])
  }

  /// Whether the host may reach Kettu's cloud; off, its problem reports are only saved.
  public func cloudEnabled() async throws -> Bool {
    let settings = try await channel.request("settings.get", .null)
    return settings["cloud"]?["enabled"] != .bool(false)
  }

  /// Answers a Bot just-in-time target authorization request (`sessions.answerBotTargetAccess`).
  /// Passing `registerProject: true` with `.allowPermanent` promotes an unregistered local folder into a sidebar project.
  public func answerBotTargetAccess(
    _ sessionId: String, entryId: String, decision: BotTargetAccessDecision,
    projectMode: BotHostProjectMode? = nil, projectPaths: [String]? = nil, level: BotGrantLevel? = nil,
    registerProject: Bool? = nil
  ) async throws {
    var params: JSONObject = [
      "sessionId": .string(sessionId),
      "entryId": .string(entryId),
      "decision": .string(decision.rawValue),
    ]
    if let projectMode { params["projectMode"] = .string(projectMode.rawValue) }
    if let projectPaths { params["projectPaths"] = .array(projectPaths.map(JSONValue.string)) }
    if let level { params["level"] = .string(level.rawValue) }
    if registerProject == true { params["registerProject"] = .bool(true) }
    try await send("sessions.answerBotTargetAccess", .object(params))
  }

  /// 回答会话内 Bot 就地放行托管 SSH 服务器的请求（`sessions.answerBotSshAccess`）。
  public func answerBotSshAccess(
    _ sessionId: String, entryId: String, decision: BotSshAccessDecision, level: BotSshGrantLevel? = nil
  ) async throws {
    var params: JSONObject = [
      "sessionId": .string(sessionId),
      "entryId": .string(entryId),
      "decision": .string(decision.rawValue),
    ]
    if let level { params["level"] = .string(level.rawValue) }
    try await send("sessions.answerBotSshAccess", .object(params))
  }

  // MARK: - 普通会话托管 SSH 审批与租约管理

  /// 回答普通会话的 SSH 访问租约申请（`sessions.answerSshAccess`）；拒绝时不传递 `durationMinutes`。
  public func answerSshAccess(
    _ sessionId: String, entryId: String, decision: SshAccessDecision, durationMinutes: Int? = nil
  ) async throws {
    var params: JSONObject = [
      "sessionId": .string(sessionId),
      "entryId": .string(entryId),
      "decision": .string(decision.rawValue),
    ]
    if decision != .deny, let durationMinutes {
      params["durationMinutes"] = .int(SshLeaseDuration.normalized(durationMinutes))
    }
    try await send("sessions.answerSshAccess", .object(params))
  }

  /// 回答普通会话的 SSH 命令执行审批（`sessions.answerSshExec`）；拒绝时不传递 `canary` 与 `canaryAlias`。
  public func answerSshExec(
    _ sessionId: String, entryId: String, decision: SshExecDecision, canary: Bool? = nil, canaryAlias: String? = nil
  ) async throws {
    var params: JSONObject = [
      "sessionId": .string(sessionId),
      "entryId": .string(entryId),
      "decision": .string(decision.rawValue),
    ]
    if decision != .deny {
      if let canary { params["canary"] = .bool(canary) }
      if let canaryAlias, !canaryAlias.isEmpty { params["canaryAlias"] = .string(canaryAlias) }
    }
    try await send("sessions.answerSshExec", .object(params))
  }

  /// 回答普通会话的 SSH 试跑后推开审批（`sessions.answerSshRollout`）。
  public func answerSshRollout(
    _ sessionId: String, entryId: String, decision: SshRolloutDecision
  ) async throws {
    try await send(
      "sessions.answerSshRollout",
      [
        "sessionId": .string(sessionId),
        "entryId": .string(entryId),
        "decision": .string(decision.rawValue),
      ])
  }

  /// 查询宿主机上当前活跃的托管 SSH 访问租约（`ssh.listLeases`）；旧主机不支持时返回空数组。
  public func listSshLeases(sessionId: String? = nil) async throws -> [SshAccessLease] {
    var params: JSONObject = [:]
    if let sessionId { params["sessionId"] = .string(sessionId) }
    do {
      return try await call("ssh.listLeases", .object(params))
    } catch let error as HostRequestError where error.code == "unknown_method" {
      return []
    }
  }

  /// 撤销单个或全部托管 SSH 访问租约（`ssh.revokeLease`），返回实际撤销数量。
  @discardableResult
  public func revokeSshLease(leaseId: String? = nil, all: Bool? = nil) async throws -> Int {
    var params: JSONObject = [:]
    if let leaseId { params["leaseId"] = .string(leaseId) }
    if let all { params["all"] = .bool(all) }
    let result = try await channel.request("ssh.revokeLease", .object(params))
    return result["revoked"]?.intValue ?? 0
  }

  // MARK: - Visual Decision Requests

  /// Submits the user's choice for a visual decision entry (`decisions.answer`).
  @discardableResult
  public func answerDecision(
    _ sessionId: String, entryId: String, kind: DecisionAnswerKind,
    optionId: String? = nil, note: String? = nil
  ) async throws -> DecisionAnswerResult {
    var params: JSONObject = [
      "sessionId": .string(sessionId),
      "entryId": .string(entryId),
      "kind": .string(kind.rawValue),
    ]
    if let optionId, !optionId.isEmpty { params["optionId"] = .string(optionId) }
    if let note, !note.isEmpty { params["note"] = .string(note) }
    return try await call("decisions.answer", .object(params))
  }

  /// Undoes the latest decision answer (`decisions.undo`).
  @discardableResult
  public func undoDecision(_ sessionId: String, entryId: String) async throws -> DecisionUndoResult {
    try await call("decisions.undo", ["sessionId": .string(sessionId), "entryId": .string(entryId)])
  }
}
