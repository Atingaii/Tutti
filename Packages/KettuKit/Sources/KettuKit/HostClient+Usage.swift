import Foundation

extension HostClient {
  /// Per-day rows for the days `dayStarts` bounds, and the models and projects of [from, to);
  /// with `clock`, that range by hour of the day as well.
  public func usageSummary(
    dayStarts: [Double], from: Double, to: Double, scope: UsageScope, clock: ClockRequest? = nil
  ) async throws -> UsageSummary {
    var params: JSONObject = [
      "dayStarts": .array(dayStarts.map(JSONValue.double)), "from": .double(from), "to": .double(to),
      "scope": .string(scope.rawValue),
    ]
    if let clock { params["clock"] = try JSONValue(encoding: clock) }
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
  public func refreshLimits(_ agentId: String) async throws {
    try await send("agents.refreshLimits", ["agentId": .string(agentId)])
  }
}
