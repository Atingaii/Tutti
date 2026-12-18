import Foundation

// The harnesses on a host and what an agent's page changes: installing and removing what Kettu
// installed, updates, API keys, OpenCode's providers and an added agent's color.

extension HostClient {
  // MARK: The environment

  public func agentEnvironment() async throws -> EnvironmentInfo { try await call("agents.environment") }

  /// Reads the login shell's environment again and detects every harness in it.
  public func reloadEnvironment() async throws -> [AgentStatus] { try await call("agents.reloadEnvironment") }

  /// Detects the agent's harness again, or every harness, and answers every status.
  public func checkAgents(_ agentId: String? = nil) async throws -> [AgentStatus] {
    var params: JSONObject = [:]
    if let agentId { params["agentId"] = .string(agentId) }
    return try await call("agents.check", .object(params))
  }

  // MARK: Installing and removing

  /// Deletes Kettu's install of the harness and installs it again.
  public func reinstallHarness(_ agentId: String) async throws {
    try await send("agents.reinstall", ["agentId": .string(agentId)])
  }

  /// Removes what Kettu installed for the harness, and the user's own program too when asked; the
  /// agents go with the settings change that follows.
  public func uninstallHarness(_ agentId: String, removeProgram: Bool) async throws -> HarnessUninstall {
    try await call("agents.uninstall", ["agentId": .string(agentId), "removeProgram": .bool(removeProgram)])
  }

  /// Starts an agent that failed to start again.
  public func retryAgent(_ agentId: String) async throws {
    try await send("agents.retry", ["agentId": .string(agentId)])
  }

  /// Stops a running install or update, or clears a failed one.
  public func cancelAgentTask(_ agentId: String) async throws {
    try await send("agents.cancelTask", ["agentId": .string(agentId)])
  }

  // MARK: Updates

  /// Hides the harness's current update until a newer one.
  public func skipAgentUpdate(_ agentId: String) async throws {
    try await send("agents.skipUpdate", ["agentId": .string(agentId)])
  }

  public func unskipAgentUpdate(_ agentId: String) async throws {
    try await send("agents.unskipUpdate", ["agentId": .string(agentId)])
  }

  /// 取消下载、待确认的更新请求或空闲等待；新版主机返回最新更新状态，旧版主机返回 `null`。
  @discardableResult
  public func cancelUpdate() async throws -> HostUpdateStatus? {
    let result = try await channel.request("updates.cancel", .null)
    guard result != .null else { return nil }
    return try? result.decode(as: HostUpdateStatus.self)
  }

  /// Puts off the notice of the version on offer until a newer one.
  public func dismissUpdate() async throws { try await send("updates.dismiss", .null) }

  // MARK: Sign-in

  /// Hands the harness an API key to keep on the host. The key goes only into this request: the
  /// device keeps no copy, and the host never reads it back.
  public func setApiKey(_ agentId: String, key: String, baseUrl: String? = nil, model: String? = nil) async throws {
    var params: JSONObject = ["agentId": .string(agentId), "key": .string(key)]
    if let baseUrl, !baseUrl.isEmpty { params["baseUrl"] = .string(baseUrl) }
    if let model, !model.isEmpty { params["model"] = .string(model) }
    try await send("agents.setApiKey", .object(params))
  }

  public func clearApiKey(_ agentId: String) async throws {
    try await send("agents.clearApiKey", ["agentId": .string(agentId)])
  }

  /// Has OpenCode use one of a provider's saved credentials.
  public func activateProvider(_ agentId: String, providerId: String, credentialId: String) async throws {
    try await providerAction(agentId, providerId, "activate", ["credentialId": .string(credentialId)])
  }

  public func logOutProvider(_ agentId: String, providerId: String, credentialId: String) async throws {
    try await providerAction(agentId, providerId, "logout", ["credentialId": .string(credentialId)])
  }

  /// Adds an API key as a new credential of the provider, which OpenCode stores on the host.
  public func setProviderKey(_ agentId: String, providerId: String, key: String) async throws {
    try await providerAction(agentId, providerId, "set-key", ["key": .string(key)])
  }

  private func providerAction(_ agentId: String, _ providerId: String, _ action: String, _ extra: JSONObject)
    async throws
  {
    let params: JSONObject = [
      "agentId": .string(agentId), "providerId": .string(providerId), "action": .string(action),
    ]
    try await send("agents.providerAction", .object(params.merging(extra) { $1 }))
  }

  // MARK: Look

  /// One of `AgentStatus.colors` for an added agent's dot.
  public func setAgentColor(_ agentId: String, color: String) async throws {
    try await send("settings.setAgentColor", ["agentId": .string(agentId), "color": .string(color)])
  }
}
