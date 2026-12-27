import Foundation

extension HostClient {
  // MARK: An agent's sign-in

  /// Runs one of the agent's own sign-ins on the host, which answers once the agent has the
  /// account. A `delegated` method sends its page here as `agents.signInLink` meanwhile.
  public func signIn(_ agentId: String, method methodId: String) async throws {
    try await send("agents.authenticate", ["agentId": .string(agentId), "methodId": .string(methodId)])
  }

  public func cancelSignIn(_ agentId: String) async throws {
    try await send("agents.cancelSignIn", ["agentId": .string(agentId)])
  }

  /// Starts Antigravity's sign-in and answers with its page; `finishAntigravitySignIn` takes the
  /// code that page ends on.
  public func startAntigravitySignIn(_ agentId: String) async throws -> URL? {
    let answer = try await channel.request("agents.startAgyLogin", ["agentId": .string(agentId)])
    return answer["url"]?.stringValue.flatMap(URL.init(string:))
  }

  public func finishAntigravitySignIn(_ agentId: String, code: String) async throws {
    try await send("agents.finishAgyLogin", ["agentId": .string(agentId), "code": .string(code)])
  }

  public func cancelAntigravitySignIn(_ agentId: String) async throws {
    try await send("agents.cancelAgyLogin", ["agentId": .string(agentId)])
  }

  // MARK: Which agents use a provider

  /// Has an agent use exactly these providers.
  public func setAgentProviders(_ agentId: String, _ bindings: [AgentProviderBinding]) async throws
    -> AgentProvidersConfig
  {
    try await call(
      "agentProviders.setSelected",
      ["agentId": .string(agentId), "selections": .array(try bindings.map { try JSONValue(encoding: $0) })])
  }

  /// Takes one provider away from an agent; its running sessions keep the model they have.
  public func disconnectAgentProvider(_ agentId: String, providerId: String) async throws -> AgentProvidersConfig {
    try await call(
      "agentProviders.disconnect", ["agentId": .string(agentId), "providerId": .string(providerId)])
  }

  /// Turns one provider on or off for several agents, and says which of them it did not work for.
  ///
  /// An agent's providers are saved as one list, so the lists are read again first, and nothing is
  /// written when they cannot be read. Otherwise the agent would lose its other providers.
  public func setProvider(_ providerId: String, on: Bool, for agentIds: [String]) async throws -> ProviderAgentsChange {
    let known: [String: AgentProvidersConfig] = try await call("agentProviders.listAll")
    var change = ProviderAgentsChange()
    await withTaskGroup(of: (String, Result<AgentProvidersConfig, any Error>).self) { group in
      for agentId in agentIds {
        let bindings = known[agentId]?.bindings ?? []
        group.addTask {
          do {
            guard on else {
              return (agentId, .success(try await self.disconnectAgentProvider(agentId, providerId: providerId)))
            }
            return (agentId, .success(try await self.setAgentProviders(agentId, bindings.adding(providerId))))
          } catch {
            return (agentId, .failure(error))
          }
        }
      }
      for await (agentId, result) in group {
        switch result {
        case .success(let config): change.configs[agentId] = config
        case .failure(let error): change.failures[agentId] = error.localizedDescription
        }
      }
    }
    return change
  }

  /// Has the host fetch its protocol converter when it lacks it, ahead of the first session that
  /// needs it. The host fetches it then too, so a failure here is not worth a word.
  public func prepareProtocolConverter() async {
    _ = try? await channel.request("protocolBridge.ensure", .null)
  }

  // MARK: Memory

  /// Whether Bots keep notes of their own.
  public func setBotMemoryEnabled(_ enabled: Bool) async throws {
    try await send("memory.setBotEnabled", ["enabled": .bool(enabled)])
  }

  // MARK: Servers from the host's own SSH configuration

  /// The hosts `~/.ssh/config` names.
  public func sshConfigHosts() async throws -> [SshConfigCandidate] {
    let answer = try await channel.request("sshVault.discoverConfig", .null)
    if answer["state"]?.stringValue == "failed" {
      throw SshConfigUnread(reason: answer["reason"]?.stringValue)
    }
    guard case .array(let list)? = answer["candidates"] else { return [] }
    return list.compactMap(SshConfigCandidate.init(json:))
  }

  /// Adds the chosen hosts to the managed servers and answers with how many joined.
  @discardableResult
  public func importSshServers(_ hosts: [SshConfigCandidate]) async throws -> Int {
    let answer = try await channel.request(
      "sshVault.importServers", ["candidates": .array(hosts.map(\.json))])
    guard case .array(let imported)? = answer["imported"] else { return 0 }
    return imported.count
  }
}

/// What turning a provider on or off for several agents came to.
public struct ProviderAgentsChange: Sendable {
  /// The agents it worked for, with the providers they use now.
  public var configs: [String: AgentProvidersConfig] = [:]
  /// The agents it did not work for, with the reason.
  public var failures: [String: String] = [:]
}

extension [AgentProviderBinding] {
  /// The list with a provider on. One that is off only because its conversion was turned off keeps
  /// its place and settings.
  func adding(_ providerId: String) -> Self {
    guard let index = firstIndex(where: { $0.providerId == providerId }) else {
      return self + [AgentProviderBinding(providerId: providerId)]
    }
    var next = self
    if next[index].convert == false { next[index].convert = true }
    return next
  }
}

/// The host could not read its SSH configuration.
public struct SshConfigUnread: Error, Hashable, Sendable {
  public var reason: String?
}
