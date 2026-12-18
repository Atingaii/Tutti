import Foundation

// The owner's calls of a host beyond its sessions, which the host's parent answers with the checks
// of its own Settings page, and the agent host's calls that its Settings › Agents page makes.

/// daemon 对 `account.attach` RPC 的处理结果。
public struct AccountAttachResult: Sendable, Hashable {
  public enum Status: String, Sendable, Hashable {
    case attached
    case alreadySignedIn = "already_signed_in"
    case otherAccount = "other_account"
    case unsupported
  }

  public var status: Status
  public var accountId: String?
  public var clientId: String?

  public init(status: Status, accountId: String?, clientId: String?) {
    self.status = status
    self.accountId = accountId
    self.clientId = clientId
  }
}

extension HostClient {
  // MARK: Settings

  public func hostSettings() async throws -> HostSettings { try await call("settings.get") }

  /// Refused unless every key the patch sets is the host's; answers with the settings as they are.
  public func updateHostSettings(_ patch: HostSettingsPatch) async throws -> HostSettings {
    try await call("settings.update", ["patch": .object(patch.json)])
  }

  /// A program on the host for the harness, which the host checks it may run.
  public func setAgentBinary(harnessId: String, path: String) async throws -> HostSettings {
    try await call("settings.setAgentBinary", ["harnessId": .string(harnessId), "path": .string(path)])
  }

  /// A shell on the host, which the host checks it may run.
  public func setShellPath(_ path: String) async throws -> HostSettings {
    try await call("settings.setShellPath", ["path": .string(path)])
  }

  /// Adds an agent to Claude Code or Codex in a folder on the host, or a new one when `folder` is
  /// nil, and returns its id.
  public func addAgent(harnessId: String, name: String, folder: String?) async throws -> String {
    try await call(
      "settings.addAgent",
      ["harnessId": .string(harnessId), "name": .string(name), "folder": folder.map(JSONValue.string) ?? .null])
  }

  public func renameAgent(_ agentId: String, name: String) async throws {
    try await send("settings.renameAgent", ["agentId": .string(agentId), "name": .string(name)])
  }

  /// A default agent stops being registered; `trash` moves a folder Kettu made to the trash.
  public func removeAgent(_ agentId: String, trash: Bool) async throws {
    try await send("settings.removeAgent", ["agentId": .string(agentId), "trash": .bool(trash)])
  }

  // MARK: Remote access

  public func remoteStatus() async throws -> RemoteAccessStatus { try await call("remote.status") }

  /// Opens a pairing code whose progress comes to this device alone as `remote.pairing` events;
  /// nil while remote access is off. Another code this device opened is void.
  public func openPairing() async throws -> Int? { try await call("remote.pair") }

  public func closePairing(_ codeId: Int) async throws {
    try await send("remote.closePairing", ["codeId": .int(codeId)])
  }

  /// Adds the device that used the code as `name`, or turns it away.
  public func answerPairing(_ codeId: Int, add: Bool, name: String) async throws {
    try await send("remote.answerPairing", ["codeId": .int(codeId), "add": .bool(add), "name": .string(name)])
  }

  /// The request of a device of the account that waits on the host now, if any.
  public func pendingDiscovery() async throws -> DiscoveryRequest? {
    let result = try await channel.request("remote.pendingDiscovery", .null)
    return result == .null ? nil : DiscoveryRequest(json: result)
  }

  /// Adds the device of a same-account request as `name`, or turns it away; false when the
  /// request was already answered elsewhere, expired or closed.
  public func answerDiscovery(_ requestId: Int, add: Bool, name: String) async throws -> Bool {
    let result = try await channel.request(
      "remote.answerDiscovery", ["requestId": .int(requestId), "add": .bool(add), "name": .string(name)])
    return result.stringValue != "gone"
  }

  public func renameDevice(_ id: String, name: String) async throws {
    let result = try await channel.request("remote.renameDevice", ["id": .string(id), "name": .string(name)])
    if let failure = result.stringValue { throw HostRequestError(code: failure, message: failure) }
  }

  /// The device's key stops working at once and its connection ends.
  public func removeDevice(_ id: String) async throws {
    let result = try await channel.request("remote.removeDevice", ["id": .string(id)])
    if let failure = result.stringValue { throw HostRequestError(code: failure, message: failure) }
  }

  /// 通过端到端加密通道将代签发凭证下发给未登录的 daemon。
  public func accountAttach(_ delegated: DelegatedDaemon) async throws -> AccountAttachResult {
    let result = try await channel.request(
      "account.attach",
      [
        "account": .object([
          "id": .string(delegated.account.id),
          "email": .string(delegated.account.email),
          "name": delegated.account.name.map(JSONValue.string) ?? .null,
          "avatarUrl": delegated.account.avatarURL.map { JSONValue.string($0.absoluteString) } ?? .null,
        ]),
        "subscription": .string(delegated.subscription),
        "refreshToken": .string(delegated.refreshToken),
      ]
    )
    guard let raw = result["status"]?.stringValue, let status = AccountAttachResult.Status(rawValue: raw) else {
      throw HostRequestError(code: "internal", message: "Invalid account.attach result")
    }
    return AccountAttachResult(
      status: status,
      accountId: result["accountId"]?.stringValue,
      clientId: result["clientId"]?.stringValue
    )
  }

  /// The device's last 30 days, newest first.
  public func deviceActivity(_ id: String) async throws -> [DeviceActivity] {
    try await call("remote.activity", ["id": .string(id)])
  }

  /// Removes every device, this one too, and gives the host a new identity.
  public func resetRemoteAccess() async throws { try await send("remote.reset", .null) }
  public func retryDirect() async throws { try await send("remote.retryDirect", .null) }
  public func retryRelay() async throws { try await send("remote.retryRelay", .null) }
  /// Triggers a fresh latency probe across official relay regions on the host.
  public func measureRelays() async throws { try await send("remote.measureRelays", .null) }

  /// Asks the host to check the owner's own relay and switch to it once it passes. The key goes
  /// to the host alone, which keeps it and never answers with it; nil keeps the key it has.
  public func useOwnRelay(url: String, key: String?, pin: String?) async throws -> OwnRelayCheck {
    let result = try await channel.request(
      "remote.useOwnRelay",
      ["url": .string(url), "key": key.map(JSONValue.string) ?? .null, "pin": pin.map(JSONValue.string) ?? .null])
    return Self.parseOwnRelayCheck(result, fallbackUrl: url)
  }

  /// Adds a new self-hosted relay entry to a multi-relay host after verifying connectivity and key.
  public func addOwnRelay(url: String, key: String?, pin: String?, name: String? = nil) async throws -> OwnRelayCheck {
    var params: JSONObject = [
      "url": .string(url),
      "key": key.map(JSONValue.string) ?? .null,
      "pin": pin.map(JSONValue.string) ?? .null,
    ]
    if let name { params["name"] = .string(name) }
    let result = try await channel.request("remote.addOwnRelay", .object(params))
    return Self.parseOwnRelayCheck(result, fallbackUrl: url)
  }

  /// Updates an existing self-hosted relay entry by ID (`name`, `url`, `key`, `pin`, and/or `enabled`).
  public func updateOwnRelay(
    id: String,
    name: String?? = nil,
    url: String? = nil,
    key: String?? = nil,
    pin: String?? = nil,
    enabled: Bool? = nil
  ) async throws -> OwnRelayCheck {
    var params: JSONObject = ["id": .string(id)]
    if let name { params["name"] = name.map(JSONValue.string) ?? .null }
    if let url { params["url"] = .string(url) }
    if let key { params["key"] = key.map(JSONValue.string) ?? .null }
    if let pin { params["pin"] = pin.map(JSONValue.string) ?? .null }
    if let enabled { params["enabled"] = .bool(enabled) }
    let result = try await channel.request("remote.updateOwnRelay", .object(params))
    return Self.parseOwnRelayCheck(result, fallbackUrl: url ?? "")
  }

  /// Removes a saved self-hosted relay entry by ID on a multi-relay host.
  public func removeOwnRelay(id: String) async throws {
    try await send("remote.removeOwnRelay", ["id": .string(id)])
  }

  /// Reorders the host's relay priority slots (`"official"`, `"community"`, `"own:<id>"`).
  public func reorderRelays(order: [String]) async throws {
    try await send("remote.reorderRelays", ["order": .array(order.map(JSONValue.string))])
  }

  /// Switches the host's routing mode between `"priority"` and `"auto"`.
  public func setRelayMode(_ mode: RelayRoutingMode) async throws {
    try await send("remote.setRelayMode", ["mode": .string(mode.rawValue)])
  }

  private static func parseOwnRelayCheck(_ result: JSONValue, fallbackUrl: String) -> OwnRelayCheck {
    if result["ok"]?.boolValue == true {
      let features: [String]? =
        if case .array(let items)? = result["features"] {
          items.compactMap(\.stringValue)
        } else {
          nil
        }
      return .ok(
        url: result["url"]?.stringValue ?? fallbackUrl,
        pin: result["pin"]?.stringValue,
        version: result["version"]?.stringValue,
        id: result["id"]?.stringValue,
        features: features
      )
    }
    return .failed(result["problem"]?.stringValue.flatMap(OwnRelayProblem.init(rawValue:)) ?? .other)
  }

  // MARK: The host

  public func hostDetails() async throws -> HostDetails { try await call("host.info") }

  /// Read-only computer use runtime status of the host (driver availability and system permissions).
  public func computerStatus() async throws -> ComputerUseStatus { try await call("computer.status") }

  public func updateStatus() async throws -> HostUpdateStatus { try await call("updates.status") }
  public func checkForUpdate() async throws -> HostUpdateStatus { try await call("updates.check") }

  /// 开始下载更新；新版主机同步返回最新更新状态，旧版主机返回 `null`（映射为 `nil`）。
  @discardableResult
  public func downloadUpdate() async throws -> HostUpdateStatus? {
    let result = try await channel.request("updates.download", .null)
    guard result != .null else { return nil }
    return try? result.decode(as: HostUpdateStatus.self)
  }

  /// 请求主机重启以安装已就绪的更新；新版主机同步返回最新更新状态，旧版主机返回 `null`。
  @discardableResult
  public func restartToUpdate() async throws -> HostUpdateStatus? {
    let result = try await channel.request("updates.restart", .null)
    guard result != .null else { return nil }
    return try? result.decode(as: HostUpdateStatus.self)
  }

  /// 响应主机待确认的更新时机请求（立即重启 / 空闲后重启 / 取消），并返回最新更新状态。
  @discardableResult
  public func confirmUpdate(requestId: String, action: UpdateConfirmationAction) async throws -> HostUpdateStatus {
    try await call("updates.confirm", ["requestId": .string(requestId), "action": .string(action.rawValue)])
  }

  /// The entries of a folder on the host that start as the typed path's last part does: an
  /// absolute path, or one from the home folder's `~`.
  public func completePath(_ typed: String) async throws -> PathCompletion {
    try await call("paths.complete", ["path": .string(typed)])
  }

  /// The ready drive roots of a Windows host (`C:\`, `D:\`, ...) in letter order; other systems
  /// return an empty array. Older hosts without `paths.drives` throw `unknown_method`.
  public func listDrives() async throws -> [String] {
    try await call("paths.drives")
  }

  // MARK: Sessions

  /// Clears the host's session list; the agents keep their own transcripts.
  public func removeAllSessions() async throws { try await send("sessions.removeAll", .null) }

  // MARK: Diagnostics

  /// Current diagnostics state: active recording, debug mode status, and supported host actions.
  public func diagnosticsStatus() async throws -> HostDiagnosticsStatus {
    try await call("diagnostics.status")
  }

  /// Starts recording steps to reproduce on the host; desktop hosts only.
  public func startDiagnosticsRecording() async throws -> HostDiagnosticsStatus {
    try await call("diagnostics.startRecording")
  }

  /// Stops recording steps to reproduce on the host and returns the recorded span; desktop hosts only.
  public func stopDiagnosticsRecording() async throws -> DiagnosticsStopRecordingResult {
    try await call("diagnostics.stopRecording")
  }

  /// Deletes detailed record log files on the host; refused while detailed records are on.
  public func clearVerboseRecords() async throws {
    try await send("diagnostics.clearVerbose", .null)
  }

  /// Restarts the desktop app normally (leaving debug mode); never enables debug mode.
  public func restartNormally() async throws {
    try await send("diagnostics.restartNormally", .null)
  }

  // MARK: Problem reports

  /// A bundle of the host's own logs for `description` over `range`, with the extras chosen;
  /// `context` names the session and agent a drafted report came from.
  public func buildReport(
    description: String, range: ReportRange, extras: [ReportExtra], context: ReportContext? = nil
  ) async throws -> DeviceReport {
    let request: JSONValue = [
      "description": .string(description), "range": range.json,
      "extras": .array(extras.map { .string($0.rawValue) }), "context": context?.json ?? .null,
    ]
    let answer = try await channel.request("host.report", ["request": request])
    guard answer["ok"] == .bool(true) else {
      throw ReportNotBuilt(reason: answer["reason"]?.stringValue ?? "failed")
    }
    guard let ref = answer["ref"]?.stringValue,
      let zip = answer["zip"]?.stringValue.flatMap({ Data(base64Encoded: $0) })
    else { throw ReportNotBuilt(reason: "failed") }
    return DeviceReport(
      files: (try? (answer["files"] ?? []).decode(as: [DeviceReport.File].self)) ?? [],
      size: answer["size"]?.intValue ?? zip.count, ref: ref, zip: zip)
  }

  /// Submits a bundle `buildReport` gave, with the host's own sign-in.
  public func submitReport(_ ref: String) async throws -> SubmittedReport {
    let answer = try await channel.request("host.submitReport", ["ref": .string(ref)])
    guard answer["ok"] == .bool(true), let id = answer["id"]?.stringValue else {
      throw ReportNotSubmitted(reason: answer["reason"]?.stringValue ?? "failed")
    }
    return SubmittedReport(
      id: id, version: answer["version"]?.stringValue ?? "", system: answer["system"]?.stringValue ?? "")
  }

  // MARK: Agents

  /// Runs the harness's own logout on the host.
  public func logOut(_ agentId: String) async throws { try await send("agents.logout", ["agentId": .string(agentId)]) }

  /// Updates the user's own program the way it was installed; resolves once it is done.
  public func updateProgram(_ agentId: String) async throws {
    try await send("agents.updateCli", ["agentId": .string(agentId)])
  }

  /// Updates Kettu's own package for the agent; resolves once it is done.
  public func updateAgent(_ agentId: String) async throws {
    try await send("agents.update", ["agentId": .string(agentId)])
  }

  /// Installs the harness's program by `method`, or Kettu's package for it; resolves once done.
  public func installAgent(_ agentId: String, method: String? = nil) async throws {
    var params: JSONObject = ["agentId": .string(agentId)]
    if let method { params["method"] = .string(method) }
    try await send("agents.install", .object(params))
  }

  /// Reads the agent's account and plan limits again, which arrive in its status.
  public func refreshAccount(_ agentId: String) async throws {
    try await send("agents.refreshAccount", ["agentId": .string(agentId)])
  }

  /// A Claude Code agent's auto-compact windows and prompt cache duration, from its settings file;
  /// fails with the reason when the host cannot read the file, or is older than this request.
  public func claudeSettings(_ agentId: String) async throws -> ClaudeSettings {
    try await call("agents.claudeSettings", ["agentId": .string(agentId)])
  }

  /// Writes one of them into the agent's settings file and nothing else in it.
  public func setClaudeSetting(_ agentId: String, _ change: ClaudeSettingChange) async throws {
    try await send("agents.setClaudeSetting", ["agentId": .string(agentId), "change": change.json])
  }

  /// When the agent's harness compacts, in its own unit; fails with the reason when the host cannot
  /// read it. Hosts before 0.1.14 throw `unknown_method`.
  public func autoCompact(_ agentId: String) async throws -> AutoCompactSettings {
    try await call("agents.autoCompact", ["agentId": .string(agentId)])
  }

  /// Writes one value and nothing else: a nil `model` for every model, a nil `value` removes it,
  /// so the harness picks. Hosts before 0.1.14 throw `unknown_method`.
  public func setAutoCompact(_ agentId: String, model: String?, value: Int?) async throws {
    try await send(
      "agents.setAutoCompact",
      [
        "agentId": .string(agentId),
        "change": ["model": model.map(JSONValue.string) ?? .null, "value": value.map(JSONValue.int) ?? .null],
      ])
  }

  /// Spends one of the account's reset credits, which cannot be undone. `requestId`, a UUID the
  /// caller keeps, makes a retry spend no second one. Hosts before 0.1.13 throw `unknown_method`.
  public func spendReset(_ agentId: String, creditId: String, requestId: UUID) async throws -> ResetSpendCode {
    let result = try await channel.request(
      "agents.spendReset",
      [
        "agentId": .string(agentId), "creditId": .string(creditId),
        "requestId": .string(requestId.uuidString.lowercased()),
      ])
    return try (result["code"] ?? .null).decode()
  }

  /// The agents the lightweight tasks' model may be pinned to. Hosts before 0.1.13 throw
  /// `unknown_method`.
  public func lightAgents() async throws -> [LightAgent] {
    let result = try await channel.request("agents.lightAgents", .null)
    return try (result["agents"] ?? []).decode()
  }

  /// A draft of a problem report's description by the model for lightweight tasks, from where the
  /// report was opened, the error and the host's recent warnings, in `language`, a tag such as
  /// `zh-Hans`. Hosts before 0.1.13 throw `unknown_method`.
  public func draftReport(
    origin: ReportOrigin?, sessionId: String?, agentId: String?, error: String?, language: String
  ) async throws -> ReportDraft {
    try await call(
      "agents.draftReport",
      [
        "origin": origin.map { .string($0.rawValue) } ?? .null, "sessionId": sessionId.map(JSONValue.string) ?? .null,
        "agentId": agentId.map(JSONValue.string) ?? .null, "error": error.map(JSONValue.string) ?? .null,
        "language": .string(language),
      ])
  }

  /// Asks for each agent's newer version; they arrive in the statuses it returns.
  public func checkAgentUpdates() async throws -> [AgentStatus] { try await call("agents.checkUpdates") }

  /// 读取宿主机上的 Kettu 托管 SSH 服务器只读列表（`sshVault.get`）；旧主机不支持时降级为空快照。
  public func sshVault() async throws -> SshVaultSnapshot {
    do {
      return try await call("sshVault.get")
    } catch let error as HostRequestError where error.isMethodUnavailable {
      return .empty
    }
  }
}
