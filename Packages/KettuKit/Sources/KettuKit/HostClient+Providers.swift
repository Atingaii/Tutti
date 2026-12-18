import Foundation

extension HostClient {
  // MARK: Model providers (`providers.*` & `agentProviders.*`)

  public func listProviders() async throws -> [HostModelProvider] {
    try await call("providers.list")
  }

  public func getProvider(_ providerId: String) async throws -> HostModelProvider? {
    let raw = try await channel.request("providers.get", ["providerId": .string(providerId)])
    guard raw != .null else { return nil }
    return try raw.decode(as: HostModelProvider.self)
  }

  public func providerPresets(refresh: Bool = false) async throws -> ProviderPresetsState {
    try await call("providers.presets", ["refresh": .bool(refresh)])
  }

  public func createProvider(_ input: ProviderCreateInput) async throws -> HostModelProvider {
    try await call("providers.create", input.json)
  }

  public func updateProvider(_ providerId: String, patch: ProviderUpdatePatch) async throws -> HostModelProvider {
    try await call("providers.update", ["providerId": .string(providerId), "patch": patch.json])
  }

  public func setProviderApiKey(_ providerId: String, apiKey: String) async throws -> HostModelProvider {
    try await call("providers.setKey", ["providerId": .string(providerId), "apiKey": .string(apiKey)])
  }

  public func clearProviderApiKey(_ providerId: String) async throws -> HostModelProvider {
    try await call("providers.clearKey", ["providerId": .string(providerId)])
  }

  public func removeProvider(_ providerId: String) async throws {
    try await send("providers.remove", ["providerId": .string(providerId)])
  }

  public func testProvider(_ input: ProviderTestInput) async throws -> ProviderTestResult {
    try await call("providers.test", input.json)
  }

  public func refreshProviderBalance(_ providerId: String) async throws -> HostProviderBalance? {
    let raw = try await channel.request("providers.refreshBalance", ["providerId": .string(providerId)])
    guard raw != .null else { return nil }
    return try raw.decode(as: HostProviderBalance.self)
  }

  public func syncProviderModels(_ providerId: String) async throws -> ProviderSyncModelsResult {
    try await call("providers.syncModels", ["providerId": .string(providerId)])
  }

  public func applyProviderModelSync(_ input: ProviderSyncApplyInput) async throws -> HostModelProvider {
    try await call("providers.applyModelSync", input.json)
  }

  public func discoverConfigProviders(agentId: String? = nil) async throws -> [DiscoveredConfigProvider] {
    var params: JSONObject = [:]
    if let agentId { params["agentId"] = .string(agentId) }
    return try await call("providers.discover", .object(params))
  }

  public func importConfigProvider(_ input: ProviderImportInput) async throws -> ProviderImportResult {
    try await call("providers.import", input.json)
  }

  public func listAllAgentProviders() async throws -> [String: AgentProvidersConfig] {
    do {
      return try await call("agentProviders.listAll")
    } catch let error as HostRequestError where error.isMethodUnavailable {
      return [:]
    }
  }

  public func setAgentDefaultProvider(
    _ agentId: String, choice: AgentDefaultProviderChoice?
  ) async throws -> AgentProvidersConfig? {
    do {
      return try await call(
        "agentProviders.setDefault",
        [
          "agentId": .string(agentId),
          "choice": choice?.json ?? .null,
        ])
    } catch let error as HostRequestError where error.isMethodUnavailable {
      return nil
    }
  }

  public func setAgentOfficialDisabled(
    agentId: String, disabled: Bool
  ) async throws -> AgentProvidersConfig? {
    do {
      return try await call(
        "agentProviders.setOfficialDisabled",
        [
          "agentId": .string(agentId),
          "disabled": .bool(disabled),
        ])
    } catch let error as HostRequestError where error.isMethodUnavailable {
      return nil
    }
  }

  public func setSessionProvider(
    _ sessionId: String, provider: SessionProviderView?, sameProtocol: Bool = false
  ) async throws -> SessionProviderSwitchResult {
    var params: JSONObject = [
      "sessionId": .string(sessionId),
      "provider": provider?.json ?? .null,
    ]
    if sameProtocol { params["sameProtocol"] = .bool(true) }
    return try await call("sessions.setProvider", .object(params))
  }
}
