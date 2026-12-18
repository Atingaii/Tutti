import Foundation

extension AgentStatus {
  /// What tells one subscription account on any computer: the harness, the email, the plan and its
  /// tier. Nil when the agent signs in some other way or reports no email, so its account cannot be told.
  public var accountKey: String? {
    guard let account, account.kind == "account",
      let email = account.email?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(), !email.isEmpty
    else { return nil }
    let harness = harnessId ?? String(id.prefix { $0 != "~" })
    return [harness, email, account.label, account.tier ?? ""].joined(separator: "\n")
  }

  /// When its plan limits were read last; nil while it has none.
  public var limitsReadAt: Double? { limits.map(\.observedAt).max() }
}

/// The newest plan limits read of each account on any of the hosts. Limits belong to the account,
/// so an account signed in on several computers shows one reading everywhere.
public struct PlanReadings: Sendable {
  public struct Reading: Sendable, Hashable {
    /// The host and agent that read it.
    public var hostId: String
    public var agentId: String
    public var limits: [PlanLimit]
    public var readAt: Double
  }

  private var byAccount: [String: Reading] = [:]

  /// The readings of `hosts`, each given with its agents. A reading is kept whole: windows of two
  /// readings are never mixed, so a window only an older one has does not come back.
  public init(hosts: [(id: String, agents: [AgentStatus])]) {
    for host in hosts {
      for agent in host.agents {
        guard let key = agent.accountKey, let readAt = agent.limitsReadAt else { continue }
        if let kept = byAccount[key], kept.readAt >= readAt { continue }
        byAccount[key] = Reading(hostId: host.id, agentId: agent.id, limits: agent.limits, readAt: readAt)
      }
    }
  }

  public func reading(_ accountKey: String) -> Reading? { byAccount[accountKey] }

  /// The agent's limits as last read of its account on any host, or its own when its account
  /// cannot be told.
  public func limits(of agent: AgentStatus) -> [PlanLimit] {
    agent.accountKey.flatMap { byAccount[$0]?.limits } ?? agent.limits
  }
}
