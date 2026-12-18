import Foundation

extension HostClient {
  // MARK: Managed SSH Vault (`sshVault.*` & `ssh.*`)

  public func sshVaultDetails() async throws -> SshVaultFullSnapshot {
    try await call("sshVault.get")
  }

  public func setSshVaultEnabled(_ enabled: Bool) async throws -> SshVaultFullSnapshot {
    try await call("sshVault.setEnabled", ["enabled": .bool(enabled)])
  }

  public func upsertSshServer(_ input: SshServerUpsertInput) async throws -> SshVaultServer {
    try await call("sshVault.upsertServer", ["input": input.json])
  }

  public func deleteSshServers(_ ids: [String]) async throws -> SshVaultFullSnapshot {
    try await call("sshVault.deleteServers", ["ids": .array(ids.map(JSONValue.string))])
  }

  public func upsertSshCredential(_ input: SshCredentialUpsertInput) async throws -> SshCredentialMeta {
    try await call("sshVault.upsertCredential", ["input": input.json])
  }

  public func deleteSshCredential(_ id: String) async throws -> SshVaultFullSnapshot {
    try await call("sshVault.deleteCredential", ["id": .string(id)])
  }

  public func trustSshHostKeys(_ entries: [SshTrustHostKeyEntry]) async throws -> SshVaultFullSnapshot {
    let encoded = try JSONValue(encoding: entries)
    return try await call("sshVault.trustHostKeys", ["entries": encoded])
  }

  public func querySshAudit(_ query: SshAuditQuery? = nil) async throws -> [SshAuditRecord] {
    var params: JSONObject = [:]
    if let query { params["query"] = query.json }
    return try await call("sshVault.queryAudit", .object(params))
  }

  public func exportSshAudit() async throws -> String {
    try await call("sshVault.exportAudit")
  }

  public func probeSshServers(_ serverIds: [String]) async throws -> [SshProbeResult] {
    try await call("ssh.probeServers", ["serverIds": .array(serverIds.map(JSONValue.string))])
  }

  public func listSshForwards(sessionId: String? = nil) async throws -> [SshPortForward] {
    var params: JSONObject = [:]
    if let sessionId { params["sessionId"] = .string(sessionId) }
    do {
      return try await call("ssh.listForwards", .object(params))
    } catch let error as HostRequestError where error.isMethodUnavailable {
      return []
    }
  }

  @discardableResult
  public func stopSshForward(id: String? = nil, sessionId: String? = nil, all: Bool? = nil) async throws -> Int {
    var params: JSONObject = [:]
    if let id { params["id"] = .string(id) }
    if let sessionId { params["sessionId"] = .string(sessionId) }
    if let all { params["all"] = .bool(all) }
    let result = try await channel.request("ssh.stopForward", .object(params))
    return result["stopped"]?.intValue ?? 0
  }
}
