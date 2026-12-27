import Foundation

extension HostClient {
  /// Per-day rows for the days `dayStarts` bounds, and the models and projects of [from, to);
  /// with `clock`, that range by hour of the day as well. `model` and `project` keep only that
  /// one's usage, an empty string for an unknown model or no project; hosts before them answer
  /// with everything, which `UsageSummary.keeps` tells.
  public func usageSummary(
    dayStarts: [Double], from: Double, to: Double, scope: UsageScope, clock: ClockRequest? = nil,
    model: String? = nil, project: String? = nil
  ) async throws -> UsageSummary {
    var params: JSONObject = [
      "dayStarts": .array(dayStarts.map(JSONValue.double)), "from": .double(from), "to": .double(to),
      "scope": .string(scope.rawValue),
    ]
    if let clock { params["clock"] = try JSONValue(encoding: clock) }
    if let model { params["model"] = .string(model) }
    if let project { params["project"] = .string(project) }
    return try await call("usage.summary", .object(params))
  }

  public func usageTotal(from: Double, to: Double) async throws -> UsageTotal {
    try await call("usage.total", ["from": .double(from), "to": .double(to)])
  }

  public func usageStatus() async throws -> UsageStatus { try await call("usage.status") }

  /// Resolves once the scan is done; does nothing while usage on the host's computer is off.
  public func syncUsage() async throws { try await send("usage.sync", .null) }

  /// Forgets what was imported from the agent's logs and reads them again.
  public func reimportUsage(_ agentId: String) async throws {
    try await send("usage.reimport", ["agentId": .string(agentId)])
  }

  /// Deletes what Kettu counted on the host; the agents' own logs stay.
  public func clearUsageRecord() async throws { try await send("usage.clearRecord", .null) }

  /// What fills the session's context, or nil when its agent does not say.
  public func context(_ sessionId: String) async throws -> ContextBreakdown? {
    try await call("sessions.context", ["sessionId": .string(sessionId)])
  }

  /// Asks the agent for the current use of its plan limits; they arrive in its status.
  /// The host answers from its last read for a minute, and longer after failures, unless `force`,
  /// which is for a read the user asked for. Older hosts that reject `force` are retried without it.
  public func refreshLimits(_ agentId: String, force: Bool = false) async throws {
    guard force else {
      try await send("agents.refreshLimits", ["agentId": .string(agentId)])
      return
    }
    do {
      try await send("agents.refreshLimits", ["agentId": .string(agentId), "force": .bool(true)])
    } catch let error as HostRequestError where error.code == "invalid_params" || error.code == "invalid" {
      try await send("agents.refreshLimits", ["agentId": .string(agentId)])
    }
  }

  /// The plan windows and balances the host's plugins and API providers report beside its agents;
  /// nil from hosts that report none.
  public func externalQuotas() async throws -> ExternalQuotas? {
    do { return try await call("usage.externalQuotas") } catch let error as HostRequestError
      where error.code == "unknown_method"
    { return nil }
  }

  /// Reads the sources again and answers with what they report now. Older hosts that reject `force`
  /// are retried without it.
  public func refreshExternalQuotas() async throws -> ExternalQuotas? {
    do {
      return try await call("usage.refreshExternalQuotas", ["force": .bool(true)])
    } catch let error as HostRequestError where error.code == "unknown_method" {
      return nil
    } catch let error as HostRequestError where error.code == "invalid_params" || error.code == "invalid" {
      do {
        return try await call("usage.refreshExternalQuotas")
      } catch let retryError as HostRequestError where retryError.code == "unknown_method" {
        return nil
      }
    }
  }
}
